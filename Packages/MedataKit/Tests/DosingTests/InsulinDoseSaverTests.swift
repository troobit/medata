import Foundation
import GRDB
import Platform
import Records
import Testing
@testable import Dosing

/// The one write for a new insulin dose: its snapshot (section 9, 13.1, 13.4) and its link to a
/// scheduled dose (11.6, 11.7, 11.9 to 11.11). The clock is 08:00 on 2027-01-15 in Dublin, which
/// is on UTC that month, and every event is stored in that zone.
@MainActor
struct InsulinDoseSaverTests {
    private let fixture: ScheduleFixture
    private let log: EventLog
    private let store: ScheduledDoseStore
    private let saver: InsulinDoseSaver
    private let glucose = Box<GlucoseReading?>(nil)
    private let now = utc(0, 8)

    init() throws {
        fixture = try ScheduleFixture()
        log = EventLog(storage: fixture.storage) { dublin }
        let clock = fixture.clock, zone = fixture.zone, changes = fixture.changes, lines = fixture.lines
        store = ScheduledDoseStore(
            storage: fixture.storage, log: log, settings: fixture.settings, defaults: fixture.defaults,
            now: { clock.value }, zone: { zone.value }, afterChange: { changes.value += 1 },
            diagnostics: Log(category: "dosing") { _, line in lines.value.append(line) }
        )
        saver = InsulinDoseSaver(schedules: store)
    }

    // MARK: Fixture

    @discardableResult
    private func insert(_ type: EventType, _ hour: Int, _ minute: Int = 0, value: Double?, kind: String? = nil) throws -> Event {
        let draft = EventDraft(type: type, time: utc(0, hour, minute), value: value, kind: kind ?? (type == .insulin ? "bolus" : nil))
        return try write { try log.insert(draft, in: $0) }
    }

    private func write<T>(_ body: (Database) throws -> T) throws -> T {
        try fixture.storage.database.write(body)
    }

    private func read<T>(_ body: (Database) throws -> T) throws -> T {
        try fixture.storage.database.read(body)
    }

    /// What the sheet opens with at the fixture's clock.
    private func context(_ prefill: InsulinPrefill? = nil) throws -> InsulinSheetContext {
        let glucose = glucose
        let loader = DoseContextLoader(sources: DoseSources { _, _ in glucose.value }, log: log, settings: fixture.settings)
        let now = LocalInstant(fixture.clock.value, in: dublin)
        let schedules = store.all()
        return try read { try loadInsulinSheetContext($0, loader: loader, prefill: prefill, schedules: schedules, now: now) }
    }

    /// Everything a working can name, at 08:00: a 60 g intake at 07:50 as the latest; a run that
    /// ended at 07:00 with run at 10 per cent; a 20 g intake and a 2 U bolus at 06:30; a 3 U bolus
    /// at 05:00 inside the usual meal's window with no food near it; a `cgm` reading of 9.5 at 07:55.
    private struct Scene {
        var subject: Event, run: Event, earlierIntake: Event, earlierBolus: Event, usualBolus: Event
        var reading: Reading
    }

    private func scene() throws -> Scene {
        try fixture.settings.set(\.target, to: Tenths(raw: 60))
        for band in Band.allCases {
            try fixture.settings.set(\.sensitivities[band], to: Tenths(raw: 25))
        }
        try fixture.settings.set(\.[reduction: .run], to: 10)
        try fixture.settings.set(\.usualMealStart, to: 4 * 60 + 30)
        try fixture.settings.set(\.usualMealEnd, to: 5 * 60 + 30)
        try fixture.settings.set(\.usualMealGrams, to: 40)

        let usualBolus = try insert(.insulin, 5, value: 3)
        let earlierIntake = try insert(.intake, 6, 30, value: 20)
        let earlierBolus = try insert(.insulin, 6, 30, value: 2)
        let run = try insert(.activity, 7, value: 30, kind: "run")
        let subject = try insert(.intake, 7, 50, value: 60)
        let reading = try #require(try write {
            try log.insert([ReadingDraft(time: utc(0, 7, 55), value: 9.5, kind: "cgm", mark: "test")], in: $0)
        }.first)
        glucose.value = GlucoseReading(seq: reading.seq, value: Tenths(raw: 95), time: reading.time, provenance: .cgm)
        return Scene(
            subject: subject, run: run, earlierIntake: earlierIntake, earlierBolus: earlierBolus, usualBolus: usualBolus,
            reading: reading
        )
    }

    /// The scene's carbohydrate opening (row 3), saved as a 4 U bolus at the clock.
    private func savedFromScene() async throws -> (scene: Scene, opening: Opening, dose: Event) {
        let scene = try scene()
        let opening = try context().opening(for: .bolus)
        #expect(opening.sourceLine.hasPrefix("from 60 g"))
        _ = try await saver.save(NewInsulinDose(units: 4, kind: .bolus, time: now), opening: opening, adjust: nil)
        return (scene, opening, try #require(try fixture.doses().last))
    }

    private struct Snapshot: Equatable {
        var event: UUID?
        var reading: Int64?
        var version: Int
        var reference: Int64
        var suggested: Int
        var working: String
    }

    private func snapshots() throws -> [Snapshot] {
        try read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM dose_snapshot").map { row in
                Snapshot(
                    event: UUID(uuidString: row["event_id"]), reading: row["reading_seq"], version: row["rule_version"],
                    reference: row["reference_time"], suggested: row["suggested_units"], working: row["working"]
                )
            }
        }
    }

    private func names() throws -> Set<UUID> {
        Set(try read { try String.fetchAll($0, sql: "SELECT event_id FROM dose_snapshot_name") }.compactMap(UUID.init(uuidString:)))
    }

    /// A seeded basal dose, 07:30 or 19:30, switched on at noon the day before unless a test
    /// names another instant.
    private func scheduleOn(_ index: Int = 0, at instant: Date = utc(-1, 12)) throws -> ScheduledDose {
        fixture.clock.value = instant
        var dose = store.all()[index]
        dose.isOn = true
        try store.update(dose)
        fixture.clock.value = now
        return dose
    }

    private func loggedThrough(_ dose: ScheduledDose) -> Date? {
        store.all().first { $0.id == dose.id }?.loggedThrough
    }

    /// Makes every insert into `table` fail.
    private func failInserts(into table: String) throws {
        try write { try $0.execute(sql: "CREATE TRIGGER forced BEFORE INSERT ON \(table) BEGIN SELECT RAISE(ABORT, 'forced'); END") }
    }

    // MARK: Which doses have a snapshot (9.1, 9.3)

    @Test(arguments: [1, 4, 60])
    func aBolusFromTheCarbohydrateSourceKeepsItsCalculationWhateverUnitsAreSaved(units: Int) async throws {
        try insert(.intake, 7, 50, value: 60)
        let opening = try context().opening(for: .bolus)
        #expect(opening.sourceLine == "from 60 g at 5 g/U")

        _ = try await saver.save(NewInsulinDose(units: units, kind: .bolus, time: now), opening: opening, adjust: nil)
        let dose = try #require(try fixture.doses().first)
        #expect(dose.value == Double(units))
        #expect(dose.product == "Fiasp")
        let snapshot = try #require(try snapshots().first)
        #expect(snapshot.event == dose.id)
        #expect(try DoseWorking(json: snapshot.working) == opening.working)
        #expect(snapshot.suggested == 12)
    }

    @Test
    func aBolusFromTheCorrectionSourceKeepsItsCalculation() async throws {
        try fixture.settings.set(\.target, to: Tenths(raw: 60))
        try fixture.settings.set(\.sensitivities[.breakfast], to: Tenths(raw: 20))
        let reading = try #require(try write {
            try log.insert([ReadingDraft(time: utc(0, 7, 55), value: 12.4, kind: "bgl", mark: "manual")], in: $0)
        }.first)
        glucose.value = GlucoseReading(seq: reading.seq, value: Tenths(raw: 124), time: reading.time, provenance: .bgl)
        let opening = try context().opening(for: .bolus)
        #expect(opening.sourceLine == "correction from 12.4")

        _ = try await saver.save(NewInsulinDose(units: 2, kind: .bolus, time: now), opening: opening, adjust: nil)
        let snapshot = try #require(try snapshots().first)
        #expect(try DoseWorking(json: snapshot.working) == opening.working)
        #expect(snapshot.reading == reading.seq)
        #expect(try names().isEmpty)
    }

    @Test
    func aBolusFromANoBolusLineKeepsItsCalculationAtTheSubjectsTime() async throws {
        let subject = try insert(.intake, 5, value: 60)
        let opening = try context(.unbolused(subject: subject.id, time: subject.time)).opening(for: .bolus)
        #expect(opening.sourceLine == "for 60 g at 05:00")

        _ = try await saver.save(NewInsulinDose(units: 6, kind: .bolus, time: subject.time), opening: opening, adjust: nil)
        let snapshot = try #require(try snapshots().first)
        #expect(try DoseWorking(json: snapshot.working) == opening.working)
        #expect(snapshot.reference == Int64(subject.time.timeIntervalSince1970 * 1000))
        #expect(snapshot.reading == nil)
        #expect(try names() == [subject.id])
    }

    @Test
    func aBasalDoseHasNoSnapshot() async throws {
        try insert(.intake, 7, 50, value: 60)
        let opening = try context().opening(for: .bolus)
        #expect(opening.working != nil)

        _ = try await saver.save(NewInsulinDose(units: 15, kind: .basal, time: now), opening: opening, adjust: nil)
        #expect(try fixture.doses().map(\.product) == ["Lantus"])
        #expect(try snapshots().isEmpty)
    }

    @Test
    func aDoseFromAnyOtherSourceHasNoSnapshot() async throws {
        // Row 6, then row 5, then row 1, then no opening at all.
        let plain = try context().opening(for: .bolus)
        #expect(plain.sourceLine == "U")
        _ = try await saver.save(NewInsulinDose(units: 5, kind: .bolus, time: utc(0, 1)), opening: plain, adjust: nil)

        let last = try context().opening(for: .bolus)
        #expect(last.sourceLine == "last bolus")
        _ = try await saver.save(NewInsulinDose(units: 5, kind: .bolus, time: utc(0, 1, 30)), opening: last, adjust: nil)

        var bolus = store.all()[0]
        bolus.kind = .bolus
        try store.update(bolus)
        let schedule = try scheduleOn()
        let occurrence = Occurrence(schedule: schedule.id, due: utc(0, 7, 30))
        let scheduled = try context(.adjust(occurrence)).opening(for: .bolus)
        #expect(scheduled.sourceLine == "scheduled bolus")
        _ = try await saver.save(NewInsulinDose(units: 15, kind: .bolus, time: now), opening: scheduled, adjust: occurrence)

        _ = try await saver.save(NewInsulinDose(units: 5, kind: .bolus, time: utc(0, 2)), opening: nil, adjust: nil)
        #expect(try fixture.doses().count == 4)
        #expect(try snapshots().isEmpty)
    }

    // MARK: What a snapshot holds (9.2)

    @Test
    func theStoredWorkingIsTheOpeningsWithEveryItemAndItsColumnsMatch() async throws {
        let (scene, opening, dose) = try await savedFromScene()
        let working = try #require(opening.working)
        let snapshot = try #require(try snapshots().first)

        #expect(snapshot.event == dose.id)
        #expect(snapshot.working == (try working.json()))
        let stored = try DoseWorking(json: snapshot.working)
        #expect(stored == working)
        #expect(snapshot.version == DoseRule.version)
        #expect(snapshot.reference == Int64(now.timeIntervalSince1970 * 1000))
        #expect(snapshot.suggested == working.suggested)
        #expect(snapshot.reading == scene.reading.seq)

        // Every item of 9.2 is in what was stored.
        #expect(stored.ruleVersion == DoseRule.version)
        #expect(stored.subject == Subject(id: scene.subject.id, time: LocalInstant(utc(0, 7, 50), utcOffsetMinutes: 0), grams: 60))
        #expect(stored.reference == LocalInstant(now, utcOffsetMinutes: 0))
        #expect(stored.coverage?.band == .breakfast)
        #expect(stored.coverage?.ratio == Tenths(raw: 50))
        #expect(stored.coverage?.ratioIsDefault == true)
        #expect(stored.correction.reading == glucose.value)
        #expect(stored.correction.target == Tenths(raw: 60))
        #expect(stored.correction.sensitivity == Tenths(raw: 25))
        #expect(stored.correction.band == .breakfast)
        #expect(stored.correction.absent.isEmpty)
        #expect(stored.reduction.percent == 10)
        #expect(stored.reduction.lookbackHours == 36)
        #expect(stored.reduction.activities.map(\.id) == [scene.run.id])
        #expect(stored.remaining.items.map(\.bolus) == [scene.usualBolus.id, scene.earlierBolus.id])
        #expect(stored.uncovered.items.map(\.source) == [
            .assumed(bolus: scene.usualBolus.id, units: 3, time: LocalInstant(utc(0, 5), utcOffsetMinutes: 0)),
            .stored(scene.earlierIntake.id),
        ])
        #expect(stored.uncovered.items.first?.grams == 40)
        #expect(stored.result == stored.sum)
        #expect(stored.suggested == wholeUnits(stored.result))
    }

    @Test
    func aReadingTooOldToBeUsedIsNotNamed() async throws {
        try fixture.settings.set(\.target, to: Tenths(raw: 60))
        try fixture.settings.set(\.sensitivities[.breakfast], to: Tenths(raw: 25))
        try insert(.intake, 7, 50, value: 60)
        let reading = try #require(try write {
            try log.insert([ReadingDraft(time: utc(0, 7, 29), value: 9.5, kind: "cgm", mark: "test")], in: $0)
        }.first)
        glucose.value = GlucoseReading(seq: reading.seq, value: Tenths(raw: 95), time: reading.time, provenance: .cgm)

        _ = try await saver.save(NewInsulinDose(units: 12, kind: .bolus, time: now), opening: try context().opening(for: .bolus), adjust: nil)
        let snapshot = try #require(try snapshots().first)
        #expect(snapshot.reading == nil)
        #expect(try DoseWorking(json: snapshot.working).correction.absent == [.reading])
    }

    @Test
    func theNamesAreTheSubjectTheActivitiesAndTheStoredItemsOfBothSums() async throws {
        let (scene, _, _) = try await savedFromScene()
        // The assumed usual meal has no record, so no row; its bolus is named as insulin remaining.
        #expect(try names() == [scene.subject.id, scene.run.id, scene.earlierIntake.id, scene.earlierBolus.id, scene.usualBolus.id])
    }

    @Test
    func whereANamedRecordIsGoneTheDoseIsSavedWithNoSnapshot() async throws {
        let scene = try scene()
        let opening = try context().opening(for: .bolus)
        try await fixture.delete(scene.run)

        #expect(try await saver.save(NewInsulinDose(units: 4, kind: .bolus, time: now), opening: opening, adjust: nil) == .saved)
        #expect(try fixture.doses().last?.value == 4)
        #expect(try snapshots().isEmpty)
        #expect(try names().isEmpty)
    }

    @Test
    func whereTheReadingIsGoneTheDoseIsSavedWithNoSnapshot() async throws {
        let scene = try scene()
        let opening = try context().opening(for: .bolus)
        try await fixture.deletion.delete(.rows(events: [], readings: [scene.reading.seq]))

        _ = try await saver.save(NewInsulinDose(units: 4, kind: .bolus, time: now), opening: opening, adjust: nil)
        #expect(try fixture.doses().last?.value == 4)
        #expect(try snapshots().isEmpty)
    }

    // MARK: A snapshot does not change (9.4, 9.5, 10.5)

    @Test
    func editsAndSettingsLeaveTheWorkingByteIdenticalAndTheLinkAsItIs() async throws {
        let schedule = try scheduleOn()
        let scene = try scene()
        let opening = try context().opening(for: .bolus)
        // A bolus has no schedule here; the link is made by hand so the edit has one to leave.
        _ = try await saver.save(NewInsulinDose(units: 4, kind: .bolus, time: now), opening: opening, adjust: nil)
        let dose = try #require(try fixture.doses().last)
        let occurrence = Occurrence(schedule: schedule.id, due: utc(0, 7, 30))
        try write { try store.link(dose.id, to: occurrence, in: $0) }
        let before = try snapshots()
        let links = try fixture.links()

        // The dose, edited through Records.
        let edited = HandEntry.edit(dose, to: try HandEntry.insulin(units: 9, kind: .bolus, product: "Fiasp", time: utc(0, 7, 58), now: now))
        try write { try log.update(edited, in: $0) }
        // A named record, changed.
        var intake = scene.earlierIntake
        intake.value = 35
        try write { try log.update(intake, in: $0) }
        var reading = scene.reading
        reading.value = 4.2
        try write { try log.update(reading, in: $0) }
        // A setting, changed.
        try fixture.settings.set(\.ratios[.breakfast], to: Tenths(raw: 80))
        try fixture.settings.set(\.target, to: Tenths(raw: 70))

        #expect(try fixture.doses().last?.value == 9)
        #expect(try snapshots() == before)
        #expect(try snapshots().count == 1)
        #expect(try fixture.links() == links)
    }

    // MARK: Deletion (13.1, 13.4)

    @Test
    func deletingTheDoseRemovesItsSnapshotAndLinkOnly() async throws {
        let schedule = try scheduleOn()
        let (_, _, dose) = try await savedFromScene()
        try write { try store.link(dose.id, to: Occurrence(schedule: schedule.id, due: utc(0, 7, 30)), in: $0) }
        let events = try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM event") }

        try await fixture.delete(dose)
        #expect(try snapshots().isEmpty)
        #expect(try names().isEmpty)
        #expect(try fixture.links().isEmpty)
        #expect(try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM event") } == events.map { $0 - 1 })
        #expect(try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM reading") } == 1)
    }

    @Test(arguments: 0..<6)
    func deletingANamedRecordRemovesTheSnapshotAndLeavesTheDoseItsLinkAndTheRest(which: Int) async throws {
        let schedule = try scheduleOn()
        let (scene, _, dose) = try await savedFromScene()
        try write { try store.link(dose.id, to: Occurrence(schedule: schedule.id, due: utc(0, 7, 30)), in: $0) }
        let events = try #require(try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM event") })
        #expect(try snapshots().count == 1)

        // The subject, an intake behind the uncovered sum, an activity, two earlier boluses, the reading.
        let named = [scene.subject, scene.earlierIntake, scene.run, scene.earlierBolus, scene.usualBolus]
        if which < named.count {
            try await fixture.delete(named[which])
            #expect(try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM event") } == events - 1)
        } else {
            try await fixture.deletion.delete(.rows(events: [], readings: [scene.reading.seq]))
            #expect(try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM event") } == events)
        }
        #expect(try snapshots().isEmpty)
        #expect(try names().isEmpty)
        #expect(try fixture.doses().contains { $0.id == dose.id })
        #expect(try fixture.links().map(\.event) == [dose.id])
    }

    @Test
    func deletingAMealASnapshotNamesRemovesIt() async throws {
        let meal = try insert(.meal, 7, 50, value: 60)
        _ = try await saver.save(NewInsulinDose(units: 12, kind: .bolus, time: now), opening: try context().opening(for: .bolus), adjust: nil)
        #expect(try names() == [meal.id])

        try await fixture.delete(meal)
        #expect(try snapshots().isEmpty)
        #expect(try fixture.doses().count == 1)
    }

    // MARK: Adjust (11.6)

    @Test
    func withAdjustOutstandingTheSaveLogsThatOccurrenceAtTheTimeTheSheetHolds() async throws {
        let schedule = try scheduleOn()
        let occurrence = Occurrence(schedule: schedule.id, due: utc(0, 7, 30))
        let changes = fixture.changes.value

        // 03:00 is too early for the matcher to log it, so the link is Adjust's.
        let outcome = try await saver.save(NewInsulinDose(units: 12, kind: .basal, time: utc(0, 3)), opening: nil, adjust: occurrence)
        #expect(outcome == .logged(occurrence))
        let dose = try #require(try fixture.doses().first)
        #expect(dose.time == utc(0, 3))
        #expect(dose.value == 12)
        #expect(try fixture.links() == [ScheduleFixture.Link(event: dose.id, schedule: schedule.id, due: occurrence.due)])
        #expect(loggedThrough(schedule) == occurrence.due)
        #expect(try fixture.outstanding(store).isEmpty)
        #expect(fixture.changes.value == changes + 1)
        #expect(fixture.lines.value == ["event=occurrence_logged schedule=\(schedule.id.uuidString)"])
    }

    @Test
    func withAdjustNoLongerOutstandingTheDoseIsSavedAndTheMatcherRuns() async throws {
        let schedule = try scheduleOn()
        let occurrence = Occurrence(schedule: schedule.id, due: utc(0, 7, 30))
        #expect(try store.log(occurrence, at: now))

        // Nothing matches a dose at 08:05: the morning's is logged and the next is a day away.
        fixture.clock.value = utc(0, 8, 5)
        #expect(try await saver.save(NewInsulinDose(units: 12, kind: .basal, time: utc(0, 8, 5)), opening: nil, adjust: occurrence) == .saved)
        #expect(try fixture.doses().count == 2)
        #expect(try fixture.links().count == 1)

        // The evening schedule's occurrence is 20 minutes off, and the matcher logs it.
        let evening = try scheduleOn(1, at: utc(0, 8, 5))
        fixture.clock.value = utc(0, 19, 10)
        let next = Occurrence(schedule: evening.id, due: utc(0, 19, 30))
        #expect(try await saver.save(NewInsulinDose(units: 12, kind: .basal, time: utc(0, 19, 10)), opening: nil, adjust: occurrence) == .logged(next))
        #expect(try fixture.links().map(\.due) == [occurrence.due, next.due])
    }

    // MARK: Matching (11.9 to 11.11)

    @Test
    func aDoseThatMatchesIsLinkedAndItsOccurrenceLogged() async throws {
        let schedule = try scheduleOn()
        let occurrence = Occurrence(schedule: schedule.id, due: utc(0, 7, 30))
        let changes = fixture.changes.value

        #expect(try await saver.save(NewInsulinDose(units: 10, kind: .basal, time: utc(0, 7, 45)), opening: nil, adjust: nil) == .logged(occurrence))
        let dose = try #require(try fixture.doses().first)
        #expect(try fixture.links() == [ScheduleFixture.Link(event: dose.id, schedule: schedule.id, due: occurrence.due)])
        #expect(loggedThrough(schedule) == occurrence.due)
        #expect(try fixture.outstanding(store).isEmpty)
        #expect(fixture.changes.value == changes + 1)

        // A second dose of that kind has no occurrence left to log.
        #expect(try await saver.save(NewInsulinDose(units: 10, kind: .basal, time: utc(0, 7, 50)), opening: nil, adjust: nil) == .saved)
        #expect(try fixture.links().count == 1)
        #expect(fixture.lines.value == ["event=occurrence_logged schedule=\(schedule.id.uuidString)"])
    }

    @Test
    func aBolusNeverLogsABasalSchedule() async throws {
        _ = try scheduleOn()
        #expect(try await saver.save(NewInsulinDose(units: 10, kind: .bolus, time: utc(0, 7, 45)), opening: nil, adjust: nil) == .saved)
        #expect(try fixture.links().isEmpty)
        #expect(try fixture.outstanding(store).count == 1)
    }

    @Test
    func aDoseHoursEarlyIsAskedAboutAndNothingIsWrittenForIt() async throws {
        // Switched on this morning, so no earlier occurrence is outstanding.
        let evening = try scheduleOn(1, at: now)
        fixture.clock.value = utc(0, 17, 30)
        let occurrence = Occurrence(schedule: evening.id, due: utc(0, 19, 30))

        let outcome = try await saver.save(NewInsulinDose(units: 15, kind: .basal, time: utc(0, 17, 30)), opening: nil, adjust: nil)
        let dose = try #require(try fixture.doses().first)
        #expect(outcome == .ask(ScheduleQuestion(occurrence: occurrence, dose: dose.id, schedule: evening)))
        guard case .ask(let question) = outcome else { return }
        #expect(question.text == "Is this your 19:30 basal?")
        #expect(try fixture.links().isEmpty)
        #expect(loggedThrough(evening) == nil)
        #expect(fixture.lines.value.isEmpty)

        // Left unanswered, it comes due as usual.
        fixture.clock.value = utc(0, 19, 30)
        #expect(try fixture.outstanding(store) == [occurrence])
    }

    @Test
    func confirmWritesTheLinkWhereTheDoseStillExistsAndHasNone() async throws {
        // Switched on this morning, so no earlier occurrence is outstanding.
        let evening = try scheduleOn(1, at: now)
        fixture.clock.value = utc(0, 17, 30)
        guard case .ask(let question) = try await saver.save(NewInsulinDose(units: 15, kind: .basal, time: utc(0, 17, 30)), opening: nil, adjust: nil)
        else {
            Issue.record("the dose was not asked about")
            return
        }
        let changes = fixture.changes.value

        try store.confirm(question)
        #expect(try fixture.links() == [ScheduleFixture.Link(event: question.dose, schedule: evening.id, due: question.occurrence.due)])
        #expect(loggedThrough(evening) == question.occurrence.due)
        #expect(fixture.changes.value == changes + 1)
        fixture.clock.value = utc(0, 19, 30)
        #expect(try fixture.outstanding(store).isEmpty)

        // A second `Yes` for a dose that now has a link writes nothing.
        try store.confirm(ScheduleQuestion(occurrence: Occurrence(schedule: evening.id, due: utc(1, 19, 30)), dose: question.dose, schedule: evening))
        #expect(try fixture.links().count == 1)
        #expect(loggedThrough(evening) == question.occurrence.due)
        #expect(fixture.changes.value == changes + 1)
        #expect(fixture.lines.value == ["event=occurrence_logged schedule=\(evening.id.uuidString)"])
    }

    @Test
    func confirmForADoseThatIsGoneWritesNothing() async throws {
        // Switched on this morning, so no earlier occurrence is outstanding.
        let evening = try scheduleOn(1, at: now)
        fixture.clock.value = utc(0, 17, 30)
        guard case .ask(let question) = try await saver.save(NewInsulinDose(units: 15, kind: .basal, time: utc(0, 17, 30)), opening: nil, adjust: nil)
        else {
            Issue.record("the dose was not asked about")
            return
        }
        try await fixture.delete(try #require(try fixture.doses().first))

        try store.confirm(question)
        #expect(try fixture.links().isEmpty)
        #expect(loggedThrough(evening) == nil)
        #expect(fixture.lines.value.isEmpty)
    }

    // MARK: Failure (11.7)

    @Test(arguments: ["event", "dose_snapshot", "dose_snapshot_name", "insulin_schedule_link"])
    func aFailureAtAnyStepLeavesNothingWrittenAndTheOccurrenceOutstanding(table: String) async throws {
        var schedule = store.all()[0]
        schedule.kind = .bolus
        try store.update(schedule)
        schedule = try scheduleOn()
        let occurrence = Occurrence(schedule: schedule.id, due: utc(0, 7, 30))
        try insert(.intake, 7, 50, value: 60)
        let opening = try context().opening(for: .bolus)
        #expect(opening.working != nil)
        let changes = fixture.changes.value
        try failInserts(into: table)

        await #expect(throws: (any Error).self) {
            try await saver.save(NewInsulinDose(units: 12, kind: .bolus, time: now), opening: opening, adjust: occurrence)
        }
        #expect(try fixture.doses().isEmpty)
        #expect(try snapshots().isEmpty)
        #expect(try names().isEmpty)
        #expect(try fixture.links().isEmpty)
        #expect(try fixture.outstanding(store) == [occurrence])
        #expect(loggedThrough(schedule) == nil)
        #expect(fixture.changes.value == changes)
    }

    @Test
    func unitsOutsideTheirRangeAreNotSaved() async throws {
        await #expect(throws: EntryError.self) {
            try await saver.save(NewInsulinDose(units: 61, kind: .bolus, time: now), opening: nil, adjust: nil)
        }
        #expect(try fixture.doses().isEmpty)
    }
}
