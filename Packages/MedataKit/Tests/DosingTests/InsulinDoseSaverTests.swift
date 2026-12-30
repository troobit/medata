import Foundation
import GRDB
import Records
import Synchronization
import Testing
@testable import Dosing

/// The one write behind a new insulin dose: the dose, its snapshot and its scheduled dose (dosing 9.1–9.5,
/// 11.6, 11.7, 11.9–11.11, 13.1, 13.4). It is 13:00 UTC on 2027-01-15 and every ratio is 10.0 g/U.
@MainActor
final class InsulinDoseSaverTests {
    private let suite = "InsulinDoseSaverTests-\(UUID())"
    private let settings: InsulinSettingsStore
    private let database: DosingDatabase
    private let schedules: ScheduledDoseStore
    private let saver: InsulinDoseSaver
    private let glucose = StubGlucose()
    private let clock = TestClock(at(13).instant)
    private let changes = Changes()

    /// How many doses were stored each time the change was announced.
    private final class Changes: Sendable {
        private let counts = Mutex<[Int]>([])
        var all: [Int] { counts.withLock { $0 } }
        func add(_ count: Int) { counts.withLock { $0.append(count) } }
    }

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        settings = InsulinSettingsStore(defaults: defaults)
        database = try DosingDatabase(zone: .gmt)
        schedules = ScheduledDoseStore(
            storage: database.storage, log: database.log, settings: settings, defaults: defaults, now: { [clock] in clock.now },
            zone: { .gmt }, afterChange: { [changes, storage = database.storage] in
                changes.add((try? storage.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM event WHERE type = 'insulin'") } ?? 0) ?? 0)
            }
        )
        saver = InsulinDoseSaver(schedules: schedules)
        for band in Band.allCases {
            try settings.set(\.ratios[band], to: Tenths(raw: 100))
        }
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // MARK: Helpers

    @discardableResult
    private func save(
        _ units: Int = 6, _ kind: InsulinKind = .bolus, at time: Date? = nil, opening: Opening? = nil, adjust: Occurrence? = nil
    ) async throws -> SaveOutcome {
        try await saver.save(NewInsulinDose(units: units, kind: kind, time: time ?? clock.now), opening: opening, adjust: adjust)
    }

    private func context(_ prefill: InsulinPrefill? = nil) throws -> InsulinSheetContext {
        let loader = DoseContextLoader(log: database.log, sources: glucose.sources, settings: settings)
        return try database.read {
            try loadInsulinSheetContext($0, loader: loader, schedules: schedules, prefill: prefill, now: LocalInstant(clock.now, in: .gmt))
        }
    }

    private func opening(_ context: InsulinSheetContext) -> Opening {
        context.opening(for: .bolus, markers: [], zone: .gmt)
    }

    /// The newest insulin dose written.
    private func written() throws -> Event {
        let doses = try database.read { try self.database.log.events(in: [.insulin], from: .distantPast, to: .distantFuture, in: $0) }
        return try #require(doses.max { $0.seq < $1.seq })
    }

    private func count(_ table: String) throws -> Int {
        try database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table)") ?? 0 }
    }

    private func snapshot(of dose: Event) throws -> Row? {
        try database.read { try Row.fetchOne($0, sql: "SELECT * FROM dose_snapshot WHERE event_id = ?", arguments: [dose.id.uuidString]) }
    }

    private func names(of dose: Event) throws -> Set<UUID> {
        let ids = try database.read {
            try String.fetchAll($0, sql: "SELECT event_id FROM dose_snapshot_name WHERE snapshot_id = ?", arguments: [dose.id.uuidString])
        }
        #expect(Set(ids).count == ids.count)
        return Set(ids.compactMap(UUID.init(uuidString:)))
    }

    /// The occurrence a dose is linked to.
    private func link(of dose: Event) throws -> Occurrence? {
        try database.read { db in
            try Row.fetchOne(db, sql: "SELECT schedule_id, due FROM insulin_schedule_link WHERE event_id = ?", arguments: [dose.id.uuidString])
                .flatMap { row in UUID(uuidString: row["schedule_id"]).map { Occurrence(schedule: $0, due: Date(milliseconds: row["due"])) } }
        }
    }

    /// Adds a scheduled dose that counts from the start of the day, and gives today's occurrence.
    private func schedule(_ hour: Int, _ minute: Int = 0, _ kind: InsulinKind = .basal) throws -> Occurrence {
        let now = clock.now
        clock.now = at(0).instant
        let dose = ScheduledDose(minuteOfDay: hour * 60 + minute, units: 15, kind: kind, isOn: true)
        try schedules.add(dose)
        clock.now = now
        return Occurrence(schedule: dose.id, due: at(hour, minute).instant)
    }

    private func outstanding(_ occurrence: Occurrence) throws -> Bool {
        let doses = try database.read(schedules.all(in:))
        return doses.first { $0.id == occurrence.schedule }.flatMap { ScheduleClock.outstanding($0, now: clock.now, zone: .gmt) } == occurrence
    }

    /// Everything a snapshot can name, recorded before the sheet opens on the meal.
    private struct Named {
        let meal: Event, snack: Event, run: Event, earlier: Event, assumed: Event
        let reading: Reading
        var events: [Event] { [meal, snack, run, earlier, assumed] }
    }

    /// A 60 g meal ten minutes ago. Before it: a 20 g snack with 1 U, a run, a reading, and 4 U at
    /// 09:00 with no food, for which the usual meal is assumed.
    private func recordEverything() throws -> Named {
        try settings.set(\.target, to: Tenths(raw: 60))
        try settings.set(\.sensitivities[.lunch], to: Tenths(raw: 20))
        try settings.set(\.[reduction: .run], to: 10)
        try settings.set(\.usualMeal.start, to: 8 * 60)
        try settings.set(\.usualMeal.end, to: 10 * 60)
        try settings.set(\.usualMeal.grams, to: 40)
        let named = Named(
            meal: try database.insert(.meal, at: at(12, 50).instant, value: 60), snack: try database.insert(.intake, at: at(11).instant, value: 20),
            run: try database.insert(.activity, at: at(7).instant, value: 30, kind: "run"),
            earlier: try database.insert(.insulin, at: at(11, 5).instant, value: 1, kind: "bolus"),
            assumed: try database.insert(.insulin, at: at(9).instant, value: 4, kind: "bolus"),
            reading: try database.insertReading(at: at(12, 55).instant, value: 12.4)
        )
        glucose.reading = GlucoseReading(seq: named.reading.seq, value: Tenths(raw: 124), time: named.reading.time, provenance: .cgm)
        return named
    }

    // MARK: The dose

    @Test func aDoseIsOneManualEventWithTheProductSetForItsKind() async throws {
        try settings.set(\.bolusProduct, to: "NovoRapid")

        #expect(try await save(12, at: at(12, 30).instant) == .saved)

        let dose = try written()
        #expect(dose.time == at(12, 30).instant)
        #expect(dose.value == 12)
        #expect(dose.kind == "bolus")
        #expect(dose.mark == HandEntry.manual)
        #expect(dose.product == "NovoRapid")
        try await save(15, .basal)
        #expect(try written().product == "Lantus")
        #expect(try count("event") == 2)
    }

    @Test func aDoseOutOfRangeOrLaterThanThePresentIsRefused() async throws {
        for (units, seconds) in [(0, 0.0), (61, 0), (6, 1)] {
            await #expect(throws: EntryError.outOfRange) { try await self.save(units, at: self.clock.now + seconds) }
        }
        #expect(try count("event") == 0)
        #expect(changes.all.isEmpty)
    }

    // MARK: The snapshot (9.1–9.3)

    @Test(arguments: [6, 1, 60])
    func aBolusFromEachCalculatedOpeningIsStoredWithItWhateverItsUnits(units: Int) async throws {
        let missed = try database.insert(.intake, at: at(10).instant, value: 60)
        let line = try context(.unbolused(subject: missed.id, time: missed.time))
        let correction = try context()
        try database.insert(.intake, at: at(12, 50).instant, value: 30)
        let carbohydrate = try context()
        let openings = [opening(line), opening(correction), opening(carbohydrate)]
        #expect(openings.map(\.sourceLine) == ["for 60 g at 10:00", "correction", "from 30 g at 10 g/U"])

        for opening in openings {
            try await save(units, opening: opening)
            let row = try #require(try snapshot(of: written()))
            #expect(try DoseJSON.decode(DoseWorking.self, from: row["working"]) == opening.working)
            #expect(try written().value == Double(units))
        }
    }

    @Test func aBasalDoseAndAnOpeningThatWasNotCalculatedStoreNone() async throws {
        // Everything it names is stored, so a snapshot of it could be.
        try database.insert(.intake, at: at(12, 50).instant, value: 60)
        let calculated = opening(try context())
        #expect(calculated.working != nil)
        let openings: [(InsulinKind, Opening?)] = [
            (.basal, calculated), (.bolus, Opening(units: 4, sourceLine: "scheduled bolus")), (.bolus, Opening(units: 4, sourceLine: "last bolus")),
            (.bolus, Opening(units: 5, sourceLine: "U")), (.bolus, nil),
        ]
        for (kind, opening) in openings {
            try await save(6, kind, opening: opening)
        }
        #expect(try count("event") == openings.count + 1)
        #expect(try count("dose_snapshot") == 0)
        #expect(try count("dose_snapshot_name") == 0)
    }

    @Test func theSnapshotHoldsTheWholeWorkingAndNamesEveryRecordInIt() async throws {
        let named = try recordEverything()
        let opening = opening(try context())
        let working = try #require(opening.working)
        // Every item of 9.2 is there to be kept.
        #expect(working.subject?.id == named.meal.id)
        #expect(working.reduction.activities.map(\.id) == [named.run.id])
        #expect(working.remaining.items.map(\.id) == [named.assumed.id, named.earlier.id])
        #expect(working.uncovered.items.map(\.source) == [
            .assumed(bolus: named.assumed.id, units: 4, time: at(9)), .stored(id: named.snack.id),
        ])
        #expect(working.correction.reading?.seq == named.reading.seq)

        try await save(opening.units, opening: opening)

        let dose = try written()
        let row = try #require(try snapshot(of: dose))
        #expect(try DoseJSON.decode(DoseWorking.self, from: row["working"]) == working)
        #expect(row["rule_version"] == DoseRule.version)
        #expect(row["reference_time"] == clock.now.milliseconds)
        #expect(row["suggested_units"] == working.suggested)
        #expect(row["reading_seq"] == named.reading.seq)
        // The assumed meal is no record. Its bolus is named as insulin remaining.
        #expect(try names(of: dose) == Set(named.events.map(\.id)))
        #expect(try count("event") == named.events.count + 1)
    }

    @Test func aCorrectionWithNoReadingNamesNone() async throws {
        try database.insert(.intake, at: at(10).instant, value: 60)
        try await save(opening: opening(try context()))
        let row = try #require(try snapshot(of: written()))
        #expect(row["reading_seq"] == nil as Int64?)
    }

    /// Nothing of a deleted record may be stored again (13.4).
    @Test(arguments: ["event", "reading"])
    func aDoseWhoseWorkingNamesADeletedRecordIsSavedWithNoSnapshot(table: String) async throws {
        let named = try recordEverything()
        let opening = opening(try context())
        try database.write { db in
            try db.execute(sql: "DELETE FROM \(table) WHERE seq = ?", arguments: [table == "event" ? named.run.seq : named.reading.seq])
        }

        #expect(try await save(opening: opening) == .saved)

        #expect(try written().value == 6)
        #expect(try count("dose_snapshot") == 0)
        #expect(try count("dose_snapshot_name") == 0)
    }

    // MARK: What changes a snapshot (9.4, 9.5, 13.1, 13.4)

    /// A bolus saved from the meal, linked to a scheduled bolus, with everything it names.
    private func saveLinkedBolus() async throws -> (dose: Event, named: Named) {
        let occurrence = try schedule(13, 0, .bolus)
        let named = try recordEverything()
        #expect(try await save(opening: opening(try context())) == .logged(occurrence))
        return (try written(), named)
    }

    @Test func anEditOfTheDoseOfANamedRecordOrOfASettingLeavesTheSnapshotAndTheLink() async throws {
        let (dose, named) = try await saveLinkedBolus()
        let before = try ["dose_snapshot", "dose_snapshot_name", "insulin_schedule_link"].map(database.rows)

        let draft = try HandEntry.insulin(units: 9, kind: .basal, product: "Lantus", time: dose.time - 600, now: clock.now)
        try database.write { db in
            try database.log.update(HandEntry.edit(dose, to: draft), in: db)
            var (meal, run, reading) = (named.meal, named.run, named.reading)
            (meal.value, run.time, reading.value) = (10, run.time - 60, 4)
            try database.log.update(meal, in: db)
            try database.log.update(run, in: db)
            try database.log.update(reading, in: db)
        }
        try settings.set(\.ratios[.lunch], to: Tenths(raw: 200))
        try settings.set(\.target, to: nil)

        #expect(try ["dose_snapshot", "dose_snapshot_name", "insulin_schedule_link"].map(database.rows) == before)
        #expect(try written().value == 9)
    }

    @Test func deletingTheDoseRemovesItsSnapshotAndItsLinkOnly() async throws {
        let (dose, named) = try await saveLinkedBolus()

        try await database.delete(.rows(events: [dose.seq], readings: []))

        #expect(try count("dose_snapshot") + count("dose_snapshot_name") + count("insulin_schedule_link") == 0)
        #expect(try count("event") == named.events.count)
        #expect(try count("reading") == 1)
    }

    @Test(arguments: 0..<6)
    func deletingANamedRecordRemovesTheSnapshotAndLeavesTheDoseAndItsLink(index: Int) async throws {
        let (dose, named) = try await saveLinkedBolus()
        let link = try link(of: dose)

        if index < named.events.count {
            try await database.delete(.rows(events: [named.events[index].seq], readings: []))
        } else {
            try await database.delete(.rows(events: [], readings: [named.reading.seq]))
        }

        #expect(try count("dose_snapshot") == 0)
        #expect(try count("dose_snapshot_name") == 0)
        #expect(try written() == dose)
        #expect(try self.link(of: dose) == link)
        #expect(link != nil)
        #expect(try count("event") + count("reading") == named.events.count + 1)
    }

    // MARK: The scheduled dose (11.6, 11.9, 11.10)

    @Test func aDoseFromAdjustLogsItsOccurrenceAtTheTimeTheSheetHolds() async throws {
        let morning = try schedule(8)
        let noon = try schedule(12)

        // Nearer to noon, and of another kind than the schedule: `Adjust` names the occurrence.
        #expect(try await save(9, .bolus, at: at(12, 10).instant, adjust: morning) == .logged(morning))

        let dose = try written()
        #expect(dose.time == at(12, 10).instant)
        #expect(dose.value == 9)
        #expect(try link(of: dose) == morning)
        #expect(try !outstanding(morning))
        #expect(try outstanding(noon))
        #expect(schedules.all().first { $0.id == morning.schedule }?.loggedThrough == morning.due)
    }

    /// The one Home shows can be adjusted before it is due (11.8). Its dose would otherwise be asked about.
    @Test func aDoseFromAdjustLogsTheOccurrenceShownBeforeItIsDue() async throws {
        let afternoon = try schedule(14, 30)
        #expect(ScheduleClock.shown(try database.read(schedules.all(in:)), now: clock.now, zone: .gmt) == afternoon)

        #expect(try await save(12, .basal, at: at(12, 50).instant, adjust: afternoon) == .logged(afternoon))

        let dose = try written()
        #expect(dose.time == at(12, 50).instant)
        #expect(try link(of: dose) == afternoon)
        clock.now = afternoon.due
        #expect(try !outstanding(afternoon))
    }

    @Test func aWriteGivesTheStoredDoseWithItsOutcome() async throws {
        let afternoon = try schedule(14)
        try await save(4)
        let (event, outcome) = try await saver.write(NewInsulinDose(units: 15, kind: .basal, time: clock.now), opening: nil, adjust: nil)
        #expect(event == (try written()))
        #expect(event.kind == "basal")
        #expect(outcome == .logged(afternoon))
    }

    @Test func aDoseFromAdjustMoreThanTwoHoursEarlyIsMatchedAsAnyOther() async throws {
        let afternoon = try schedule(15, 1)
        let outcome = try await save(15, .basal, adjust: afternoon)
        let dose = try written()
        #expect(outcome == .ask(ScheduleQuestion(occurrence: afternoon, dose: dose.id, text: "Is this your 15:01 basal?")))
        #expect(try link(of: dose) == nil)
    }

    @Test func aDoseFromAdjustWhoseOccurrenceHasEndedIsMatchedAsAnyOther() async throws {
        let morning = try schedule(8)
        #expect(try schedules.log(morning, at: clock.now))
        let noon = try schedule(12)

        #expect(try await save(15, .basal, adjust: morning) == .logged(noon))
        #expect(try link(of: written()) == noon)

        #expect(try await save(15, .basal, adjust: morning) == .saved)
        #expect(try link(of: written()) == nil)
        #expect(try count("insulin_schedule_link") == 2)
    }

    @Test func aDoseFromAnHourBeforeItsTimeIsLoggedWithoutAsking() async throws {
        let afternoon = try schedule(14)
        #expect(try await save(12, .basal) == .logged(afternoon))
        #expect(try link(of: written()) == afternoon)
        clock.now = at(14, 1).instant
        #expect(try !outstanding(afternoon))
    }

    @Test func aDoseEarlierThanThatIsAskedAboutAndNothingIsWrittenForIt() async throws {
        let evening = try schedule(18)

        let outcome = try await save(15, .basal)

        let dose = try written()
        #expect(outcome == .ask(ScheduleQuestion(occurrence: evening, dose: dose.id, text: "Is this your 18:00 basal?")))
        #expect(try count("insulin_schedule_link") == 0)
        #expect(schedules.all().last?.loggedThrough == nil)
        clock.now = at(18).instant
        #expect(try outstanding(evening), "unanswered, it comes due as usual")
    }

    // MARK: The answer (11.10, 11.11)

    private func ask() async throws -> (evening: Occurrence, question: ScheduleQuestion) {
        let evening = try schedule(18)
        guard case .ask(let question) = try await save(15, .basal) else {
            throw EntryError.outOfRange
        }
        return (evening, question)
    }

    @Test func yesLogsTheOccurrence() async throws {
        let (evening, question) = try await ask()
        let before = changes.all.count

        try schedules.confirm(question)

        #expect(try link(of: written()) == evening)
        #expect(schedules.all().last?.loggedThrough == evening.due)
        clock.now = at(18).instant
        #expect(try !outstanding(evening))
        #expect(changes.all.count == before + 1)
    }

    @Test func yesWritesNothingForADoseThatIsGoneOrIsLinked() async throws {
        let (evening, question) = try await ask()
        let dose = try written()
        let other = Occurrence(schedule: UUID(), due: at(7).instant)
        try database.write { try schedules.link(other, to: dose.id, in: $0) }
        let before = changes.all.count

        try schedules.confirm(question)
        #expect(try link(of: dose) == other)

        try database.write { try $0.execute(sql: "DELETE FROM event") }
        try schedules.confirm(question)
        #expect(try count("insulin_schedule_link") == 0)

        clock.now = at(18).instant
        #expect(try outstanding(evening))
        #expect(changes.all.count == before)
    }

    // MARK: Failure and the change (11.7)

    @Test(arguments: ["event", "dose_snapshot", "dose_snapshot_name", "insulin_schedule_link"])
    func aFailureAtAnyStepLeavesNothingAndTheOccurrenceOutstanding(table: String) async throws {
        let noon = try schedule(12, 0, .bolus)
        let named = try recordEverything()
        let opening = opening(try context())
        try database.write { db in
            try db.execute(sql: "CREATE TRIGGER refuse BEFORE INSERT ON \(table) BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }
        let before = changes.all.count

        await #expect(throws: DatabaseError.self) { try await self.save(opening: opening, adjust: noon) }

        #expect(try count("event") == named.events.count)
        #expect(try count("dose_snapshot") + count("dose_snapshot_name") + count("insulin_schedule_link") == 0)
        #expect(try outstanding(noon))
        #expect(changes.all.count == before)

        try database.write { try $0.execute(sql: "DROP TRIGGER refuse") }
        #expect(try await save(opening: opening, adjust: noon) == .logged(noon))
    }

    /// Reminders are planned from what is stored, so the change is announced once the dose can be read.
    @Test func eachSaveAnnouncesOneChangeOnceItHasCommitted() async throws {
        try await save()
        #expect(changes.all == [1])
        let noon = try schedule(12)
        #expect(try await save(15, .basal) == .logged(noon))
        #expect(changes.all == [1, 1, 2])
    }
}
