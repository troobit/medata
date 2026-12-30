@testable import Dosing
@testable import Estimation
import FoodLookup
import Foundation
import GRDB
@testable import Medata
@testable import MedataKit
import Navigation
import Platform
import Records
import Synchronization
import Testing
import Training
import Voice

/// Gives one answer to every question.
nonisolated struct FixedLookup: FoodLookingUp {
    let answer: FoodAnswer
    func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer] { questions.map { _ in answer } }
}

/// What a request writes, says and takes back (voice 1.1, 1.3, 1.4, 2.1, 2.2, 4.1 to 4.3, 5.2). It is 08:00 UTC on 2027-01-15.
@MainActor
struct VoiceServicesTests {
    private let fixture: EntryFixture
    private var start: Date { EntryFixture.start }
    private let siri = Heard(route: .siri, received: [:])

    init() throws {
        fixture = try EntryFixture()
        fixture.schedules.all().map(\.id).forEach(fixture.schedules.delete)
    }

    // MARK: Helpers

    /// `14:05` at so many minutes from the start, on the phone's clock.
    private func clock(_ minutes: Double = 0) -> String { EventText.time(start + minutes * 60) }

    @discardableResult
    private func record(_ understood: Understood) async throws -> Recorded {
        try await fixture.voice().record(understood, heard: siri)
    }

    /// The request resolved and recorded, as a tool does it.
    private func say(_ request: SpokenRequest, lookup: FoodAnswer? = nil) async throws -> Recorded {
        let voice = fixture.voice(lookup: lookup.map(FixedLookup.init))
        guard case .complete(let understood) = await (try voice.resolver()).resolve(request) else { throw EntryError.outOfRange }
        return try await voice.record(understood, heard: siri)
    }

    private func muffin(_ grams: Double, stated: Bool) -> FoodMatch {
        let table = FoodSource(kind: .table, name: "CoFID 2021")
        return FoodMatch(
            food: "Muffin", figure: .per100Grams(47.8), protein: .per100Grams(6.25), fat: .per100Grams(13), source: table,
            amount: MatchedAmount(grams: grams, isStated: stated, source: stated ? nil : table)
        )
    }

    /// A basal dose due every day at the minute `minutes` after the start.
    private func schedule(minutesAhead minutes: Double, _ kind: InsulinKind = .basal) throws -> Occurrence {
        let due = start + minutes * 60
        let time = Calendar.current.dateComponents([.hour, .minute], from: due)
        let dose = ScheduledDose(minuteOfDay: (time.hour ?? 0) * 60 + (time.minute ?? 0), units: 15, kind: kind, isOn: true)
        try fixture.schedules.add(dose)
        return Occurrence(schedule: dose.id, due: due)
    }

    private func count(_ table: String) throws -> Int {
        try fixture.storage.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table)") ?? 0 }
    }

    /// Everything but the two identities, which differ for every row.
    private func expectSame(_ rows: [Event], sourceLocation: SourceLocation = #_sourceLocation) throws {
        try #require(rows.count == 2, sourceLocation: sourceLocation)
        let (sheet, voice) = (rows[0], rows[1])
        #expect(voice.time == sheet.time, sourceLocation: sourceLocation)
        #expect(voice.value == sheet.value, sourceLocation: sourceLocation)
        #expect(voice.kind == sheet.kind, sourceLocation: sourceLocation)
        #expect(voice.mark == sheet.mark, sourceLocation: sourceLocation)
        #expect(voice.detail == sheet.detail, sourceLocation: sourceLocation)
        #expect(voice.zone == sheet.zone, sourceLocation: sourceLocation)
    }

    // MARK: One row, as the entry sheet's

    @Test(arguments: InsulinKind.allCases) func aDoseIsTheRowTheInsulinFormWrites(kind: InsulinKind) async throws {
        let form = InsulinFormModel(configuration: EntryConfiguration(mode: .insulin), services: fixture.services)
        form.select(kind)
        form.form.fields.units.type(keys: "4")
        try await form.save()

        let recorded = try await record(.dose(units: 4, kind: kind, time: nil))

        let doses = try fixture.events(.insulin)
        try expectSame(doses)
        #expect(doses.last?.value == 4)
        #expect(doses.last?.kind == kind.rawValue)
        #expect(doses.last?.product == fixture.settings.read().product(for: kind))
        #expect(doses.last?.product != nil)
        #expect(recorded == Recorded(ref: .event(try #require(doses.last).id), line: "4 units \(kind.rawValue), \(clock())", question: nil))
        #expect(try count("dose_snapshot") == 0)
        #expect(fixture.journal.newestFirst() == [recorded.ref])
    }

    @Test func aStatedFigureIsTheRowTheAmountFormWrites() async throws {
        let form = EntryFormModel<CarbohydrateAmount>(configuration: EntryConfiguration(mode: .carbohydrate), services: fixture.services)
        form.fields.carbs.type(keys: "40")
        _ = try await form.save()

        let recorded = try await say(.carbohydrate(grams: 40, name: nil, time: nil))
        try expectSame(try fixture.events(.intake))
        #expect(recorded.line == "40 g carbohydrate, \(clock())")
    }

    @Test func aReadingIsTheRowTheGlucoseFormWrites() async throws {
        let form = EntryFormModel<NumberEntry>(configuration: EntryConfiguration(mode: .glucose), services: fixture.services)
        form.fields.type(keys: "64")
        _ = try await form.save()

        let recorded = try await record(.glucose(value: 6.4, time: nil))
        let readings = try fixture.readings()
        #expect(readings.map(\.value) == [6.4, 6.4])
        #expect(readings.map(\.kind) == ["bgl", "bgl"])
        #expect(readings.map(\.mark) == ["manual", "manual"])
        #expect(readings.map(\.time) == [start, start])
        #expect(recorded.ref == .reading(try #require(readings.last).seq))
        #expect(recorded.line == "6.4 mmol/L, \(clock())")
        #expect(fixture.journal.newestFirst() == [recorded.ref])
    }

    @Test func anActivityIsTheRowTheActivityFormWrites() async throws {
        let form = EntryFormModel<ActivityFields>(configuration: EntryConfiguration(mode: .activity), services: fixture.services)
        form.fields.kind = .swim
        form.fields.minutes.type(keys: "30")
        _ = try await form.save()

        let recorded = try await record(.activity(kind: .swim, minutes: 30, time: nil))
        try expectSame(try fixture.events(.activity))
        #expect(recorded.line == "Swim, 30 min, \(clock())")
    }

    // MARK: Foods

    @Test func aFoodHoldsTheLookupsFiguresAndItsLineNamesTheSource() async throws {
        let recorded = try await say(.food(phrase: "160 grams of muffin", place: nil, time: nil), lookup: .match(muffin(160, stated: true)))
        #expect(recorded.line == "Muffin, 160 g: 76 g carbohydrate, CoFID 2021")
        let intake = try #require(try fixture.events(.intake).first)
        #expect(intake.value == 76)
        #expect(intake.mark == "manual")
        #expect(intake.detail == [
            "protein_g": .number(10), "fat_g": .number(21), "food": .string("Muffin"), "spoken": .string("160 grams of muffin"),
        ])
    }

    @Test func aFoodWithNoAmountSaidIsAUsualServing() async throws {
        let recorded = try await say(.food(phrase: "a muffin", place: nil, time: nil), lookup: .match(muffin(100, stated: false)))
        #expect(recorded.line == "Muffin, 100 g (usual serving): 48 g carbohydrate, CoFID 2021")
        #expect(try fixture.events(.intake).map(\.value) == [48])
    }

    @Test func aQuickAddHoldsItsValuesAndMark() async throws {
        let source = FoodSource(kind: .quickAdd, name: "Quick add")
        let match = FoodMatch(food: "A pint", figure: .perServing(17), source: source, amount: MatchedAmount(grams: nil, isStated: false, source: source))
        let recorded = try await say(.food(phrase: "a pint", place: nil, time: nil), lookup: .match(match))
        #expect(recorded.line == "A pint: 17 g carbohydrate, quick add")
        let intake = try #require(try fixture.events(.intake).first)
        #expect(intake.value == 17)
        #expect(intake.alcohol == 2.2)
        #expect(intake.mark == "quick add")
    }

    /// A zero is not stored in place of a figure the source does not have (Q27).
    @Test func aFoodOfNothingIsNotStored() async throws {
        await #expect(throws: EntryError.outOfRange) { try await record(.intake(SpokenIntake(carbs: 0, name: "Water", spoken: "water"))) }
        #expect(try fixture.events(.intake).isEmpty)
        #expect(fixture.journal.newestFirst().isEmpty)
    }

    /// The app has no lookup of its own yet: the food is asked for in grams (2.4).
    @Test func withNoLookupAFoodNeedsItsCarbohydrate() async throws {
        let resolution = await (try fixture.voice().resolver()).resolve(.food(phrase: "a muffin", place: nil, time: nil))
        #expect(resolution == .needs(.carbohydrate(food: "muffin")))
    }

    // MARK: A time that was said (4.3)

    @Test func aSaidTimeIsStoredAndEndsEveryLine() async throws {
        let time = start - 20 * 60
        let dose = try await record(.dose(units: 1, kind: .bolus, time: time))
        #expect(dose.line == "1 unit bolus, \(clock(-20))")
        let reading = try await record(.glucose(value: 10, time: time))
        #expect(reading.line == "10.0 mmol/L, \(clock(-20))")
        let food = try await record(.intake(SpokenIntake(carbs: 48, name: "Muffin", match: muffin(100, stated: true), spoken: "100 g of muffin", time: time)))
        #expect(food.line == "Muffin, 100 g: 48 g carbohydrate, CoFID 2021, \(clock(-20))")
        let pint = try await record(.intake(SpokenIntake(carbs: 17, alcohol: 2.2, name: "A pint", mark: HandEntry.quickAdd, spoken: "a pint", time: time)))
        #expect(pint.line == "A pint: 17 g carbohydrate, quick add, \(clock(-20))")
        let stated = try await record(.intake(SpokenIntake(carbs: 40, time: time)))
        #expect(stated.line == "40 g carbohydrate, \(clock(-20))")

        #expect(try fixture.events(.insulin).map(\.time) == [time])
        #expect(try fixture.events(.intake).map(\.time) == [time, time, time])
        #expect(try fixture.readings().map(\.time) == [time])
    }

    // MARK: Scheduled doses (dosing 11.9 to 11.11)

    @Test func aDoseInsideTheWindowLogsTheScheduledDose() async throws {
        let occurrence = try schedule(minutesAhead: 30)
        let recorded = try await record(.dose(units: 15, kind: .basal, time: nil))
        #expect(recorded.question == nil)
        #expect(try count("insulin_schedule_link") == 1)
        #expect(fixture.schedules.all().first?.loggedThrough == occurrence.due)
    }

    @Test func aDoseTwoHoursBeforeLeavesTheQuestion() async throws {
        let occurrence = try schedule(minutesAhead: 120)
        let recorded = try await record(.dose(units: 15, kind: .basal, time: nil))
        let dose = try #require(try fixture.events(.insulin).first)
        #expect(recorded.question == ScheduleQuestion(occurrence: occurrence, dose: dose.id, text: "Is this your \(clock(120)) basal?"))
        #expect(try count("insulin_schedule_link") == 0)
    }

    // MARK: A write that fails (1.3)

    @Test(arguments: [
        Understood.dose(units: 4, kind: .bolus, time: nil), .intake(SpokenIntake(carbs: 40)), .glucose(value: 6.4, time: nil),
        .activity(kind: .walk, minutes: nil, time: nil),
    ]) func aFailedWriteGivesNoLineAndNoJournalEntry(understood: Understood) async throws {
        try fixture.breakWrites()
        await #expect(throws: (any Error).self) { try await record(understood) }
        #expect(fixture.journal.newestFirst().isEmpty)
    }

    @Test(arguments: [0, 61]) func unitsOutOfRangeAreNotStored(units: Int) async throws {
        await #expect(throws: EntryError.outOfRange) { try await record(.dose(units: units, kind: .bolus, time: nil)) }
        #expect(try fixture.events(.insulin).isEmpty)
    }

    @Test func aDatabaseThatCannotBeOpenedThrows() async {
        let voice = VoiceServices { nil }
        #expect(throws: VoiceError.noData) { try voice.resolver() }
        await #expect(throws: VoiceError.noData) { try await voice.record(.glucose(value: 6.4, time: nil), heard: siri) }
        await #expect(throws: VoiceError.noData) { try await voice.undoLast() }
    }

    // MARK: Undo (5.2)

    @Test func undoRemovesTheNewestAndThenTheOneBefore() async throws {
        let voice = fixture.voice()
        let typed = try fixture.insert(EventDraft(type: .insulin, time: start, value: 9, kind: "bolus", mark: "manual"))
        try await record(.dose(units: 4, kind: .bolus, time: nil))
        try await record(.glucose(value: 6.4, time: nil))

        #expect(try await voice.undoLast()?.line == "6.4 mmol/L, \(clock())")
        #expect(try fixture.readings().isEmpty)
        #expect(try fixture.events(.insulin).count == 2)

        #expect(try await voice.undoLast()?.line == "4 units bolus, \(clock())")
        #expect(try fixture.events(.insulin) == [typed], "voice removes only what it wrote")
        #expect(try await voice.undoLast() == nil)
        #expect(fixture.journal.newestFirst().isEmpty)
    }

    /// The last one written, not the one with the latest time.
    @Test func theNewestIsTheOneWrittenLast() async throws {
        try await record(.dose(units: 4, kind: .bolus, time: nil))
        try await record(.dose(units: 12, kind: .basal, time: start - 3600))
        #expect(try await fixture.voice().undoLast()?.line == "12 units basal, \(clock(-60))")
        #expect(try fixture.events(.insulin).map(\.value) == [4])
    }

    @Test func aRecordDeletedMeanwhileIsPassedOver() async throws {
        try await record(.dose(units: 4, kind: .bolus, time: nil))
        try await record(.activity(kind: .walk, minutes: 30, time: nil))
        let walk = try #require(try fixture.events(.activity).first)
        try await fixture.deletion.delete(.rows(events: [walk.seq], readings: []))

        #expect(try await fixture.voice().undoLast()?.line == "4 units bolus, \(clock())")
        #expect(fixture.journal.newestFirst().isEmpty)
    }

    @Test func undoOfOneRecordRemovesThatOne() async throws {
        let dose = try await record(.dose(units: 4, kind: .bolus, time: nil))
        let walk = try await record(.activity(kind: .walk, minutes: nil, time: nil))
        #expect(try await fixture.voice().undo(dose.ref) == dose)
        #expect(try await fixture.voice().undo(dose.ref) == nil)
        #expect(try fixture.events(.insulin).isEmpty)
        #expect(fixture.journal.newestFirst() == [walk.ref])
    }

    /// A new database gives its readings the numbers an old one's had.
    @Test func undoNeverRemovesASensorsReading() async throws {
        let log = fixture.log
        let sensors = try await fixture.storage.database.write { [start] in
            try log.insert([ReadingDraft(time: start, value: 6.4, kind: "cgm", mark: "sensor")], in: $0)
        }
        fixture.journal.add(.reading(try #require(sensors.first).seq))
        #expect(try await fixture.voice().undoLast() == nil)
        #expect(try fixture.readings() == sensors)
    }

    @Test func anUndoneDoseLeavesItsScheduledDoseLogged() async throws {
        let occurrence = try schedule(minutesAhead: 30)
        try await record(.dose(units: 15, kind: .basal, time: nil))
        #expect(try await fixture.voice().undoLast() != nil)
        #expect(fixture.schedules.all().first?.loggedThrough == occurrence.due)
    }

    @Test func anUndoThatFailsKeepsTheRecordAndItsEntry() async throws {
        let dose = try await record(.dose(units: 4, kind: .bolus, time: nil))
        try fixture.refuseDeletes()
        await #expect(throws: (any Error).self) { try await fixture.voice().undoLast() }
        #expect(try fixture.events(.insulin).count == 1)
        #expect(fixture.journal.newestFirst() == [dose.ref])
    }

    // MARK: A quick add from a record (9.1, 9.2)

    /// The presets saved since the store's own three.
    private func saved() -> [Preset] {
        let starting = Set(Presets.starting.map(\.id))
        return fixture.presets.all().filter { !starting.contains($0.id) }
    }

    @discardableResult
    private func intake(_ carbs: Double, _ detail: Detail = [:], minutes: Double = 0) throws -> Event {
        try fixture.insert(EventDraft(type: .intake, time: start + minutes * 60, value: carbs, mark: "manual", detail: detail))
    }

    /// A meal's event as `MealStore` writes it: each food is 20 g of carbohydrate until it is corrected.
    @discardableResult
    private func meal(_ foods: [String?], corrections: [Change] = [], minutes: Double = 0) throws -> Event {
        let database = try #require(AppModels.foodDatabase)
        let state = MealState(
            estimate: .fixture(foods, database: database), corrections: corrections.map { Correction(change: $0) }, database: database
        )
        var draft = EventDraft(type: .meal, time: start + minutes * 60)
        MealStore.summarise(state, value: &draft.value, detail: &draft.detail)
        return try fixture.insert(draft)
    }

    @Test func aQuickAddFromAnIntakeHasItsNameAndEveryFigure() async throws {
        let detail: Detail = [
            "food": .string("Muffin"), "spoken": .string("a muffin"), "protein_g": .number(6), "fat_g": .number(13), "alcohol_std": .number(1.5),
        ]
        let event = try intake(48, detail)
        let quickAdd = try await fixture.voice().saveQuickAdd(from: .event(event.id), name: nil)
        #expect(quickAdd == Preset(id: quickAdd.id, name: "Muffin", carbs: 48, protein: 6, fat: 13, alcohol: 1.5))
        #expect(saved() == [quickAdd])
        #expect(quickAdd.id != event.id, "it names no record")

        try await fixture.deletion.delete(.rows(events: [event.seq], readings: []))
        #expect(saved() == [quickAdd])
    }

    @Test func aQuickAddMayHoldNoCarbohydrate() async throws {
        let event = try intake(0, ["food": .string("Cheddar"), "fat_g": .number(35)])
        let quickAdd = try await fixture.voice().saveQuickAdd(from: .event(event.id), name: nil)
        #expect(quickAdd.carbs == 0 && quickAdd.fat == 35 && quickAdd.protein == nil)
        #expect(saved() == [quickAdd])
    }

    @Test func anIntakeWithNoNameNeedsOne() async throws {
        let event = try intake(40)
        await #expect(throws: QuickAddError.needsName) { try await fixture.voice().saveQuickAdd(from: .event(event.id), name: nil) }
        #expect(saved().isEmpty)
        let quickAdd = try await fixture.voice().saveQuickAdd(from: .event(event.id), name: " Toast ")
        #expect(saved() == [quickAdd])
        #expect(quickAdd.name == "Toast" && quickAdd.carbs == 40)
    }

    @Test(arguments: ["", "  ", String(repeating: "a", count: 41)]) func aNameNoPresetMayHaveSavesNothing(name: String) async throws {
        let event = try intake(48, ["food": .string("Muffin")])
        await #expect(throws: QuickAddError.needsName) { try await fixture.voice().saveQuickAdd(from: .event(event.id), name: name) }
        #expect(saved().isEmpty)
    }

    /// A table's name for a food can be longer than a preset's.
    @Test func aRecordsOwnLongNameIsCut() async throws {
        let event = try intake(48, ["food": .string(String(repeating: "a", count: 60))])
        #expect(try await fixture.voice().saveQuickAdd(from: .event(event.id), name: nil).name == String(repeating: "a", count: 40))
    }

    @Test func aQuickAddFromAMealHasItsDisplayedTotalAndNoMacros() async throws {
        let foods = ["white_rice", "chicken", "pasta"]
        let whole = try await fixture.voice().saveQuickAdd(from: .event(try meal(foods).id), name: nil)
        #expect(whole.carbs == 60)
        let names = try foods.map { try #require(AppModels.foodDatabase?.food($0)).name }
        #expect(whole.name == QuickAddName.make(names))

        let corrected = try meal(foods, corrections: [.remove(row: 3)])
        let quickAdd = try await fixture.voice().saveQuickAdd(from: .event(corrected.id), name: nil)
        #expect(quickAdd == Preset(id: quickAdd.id, name: QuickAddName.make(Array(names.prefix(2))), carbs: 40))
    }

    @Test func theLastMealOrIntakeIsTheOneWithTheLatestTime() async throws {
        let voice = fixture.voice()
        await #expect(throws: QuickAddError.noRecord) { try await voice.saveQuickAdd(from: nil, name: nil) }
        try intake(48, ["food": .string("Muffin")], minutes: -10)
        try meal(["white_rice"], minutes: -30)
        try fixture.insert(EventDraft(type: .insulin, time: start, value: 9, kind: "bolus", mark: "manual"))
        #expect(try await voice.saveQuickAdd(from: nil, name: nil).carbs == 48)
        try meal(["white_rice"], minutes: -5)
        #expect(try await voice.saveQuickAdd(from: nil, name: nil).carbs == 20)
    }

    /// The units of a dose, a reading and a meal with no total are never taken for carbohydrate.
    @Test func onlyAMealOrIntakeWithAFigureIsAQuickAdd() async throws {
        let voice = fixture.voice()
        let dose = try fixture.insert(EventDraft(type: .insulin, time: start, value: 9, kind: "bolus", mark: "manual"))
        let walk = try fixture.insert(EventDraft(type: .activity, time: start, value: 30, kind: "walk", mark: "manual"))
        for ref in [.event(dose.id), .event(walk.id), .reading(1), .event(UUID()), .event(try meal([nil]).id)] as [RecordRef] {
            await #expect(throws: QuickAddError.noRecord) { try await voice.saveQuickAdd(from: ref, name: "Toast") }
        }
        #expect(saved().isEmpty)
    }

    // MARK: What developer mode keeps of a request (7.2)

    @Test func aDoseIsKeptWithWhatWasReceivedStoredAndSaid() async throws {
        fixture.developerMode.isOn = true
        let received: [String: Detail.Value] = ["units": .number(4), "time": .string("twenty minutes ago")]
        let time = start - 20 * 60
        let recorded = try await fixture.voice().record(.dose(units: 4, kind: .bolus, time: time), heard: Heard(route: .siri, received: received))
        let kept = try #require(try fixture.keptRequests().first)
        #expect(kept == SpokenRequestRecord(
            id: kept.id, at: start, route: .siri, request: "dose", received: received, recorded: .init(value: 4, kind: "bolus", time: time),
            line: recorded.line, record: recorded.ref, outcome: .recorded
        ))
    }

    @Test func aFoodAReadingAndAQuickAddAreKeptWithWhatWasMatched() async throws {
        fixture.developerMode.isOn = true
        try await record(.intake(SpokenIntake(carbs: 48, name: "Muffin", match: muffin(100, stated: false), spoken: "a muffin")))
        try await record(.glucose(value: 6.4, time: nil))
        let kept = try fixture.keptRequests()
        #expect(kept.map(\.request) == ["food", "glucose"])
        #expect(kept[0].matched == .init(food: "Muffin", source: "CoFID 2021", sourceKind: "table", grams: 100, isStated: false))
        #expect(kept[0].recorded == .init(value: 48, kind: nil, time: start))
        #expect(kept[1].recorded == .init(value: 6.4, kind: "bgl", time: start) && kept[1].matched == nil)
        try fixture.requests.deleteAll()

        try await record(.intake(SpokenIntake(carbs: 17, name: "A pint", mark: HandEntry.quickAdd, spoken: "a pint")))
        #expect(try fixture.keptRequests().map(\.matched?.food) == ["A pint"])
        #expect(try fixture.keptRequests().map(\.matched?.sourceKind) == ["quickAdd"])
    }

    @Test func aFailedWriteIsKeptAsFailedAndNamesNoRecord() async throws {
        fixture.developerMode.isOn = true
        _ = try? await record(.dose(units: 61, kind: .bolus, time: nil))
        let kept = try #require(try fixture.keptRequests().first)
        #expect(kept.outcome == .failed && kept.record == nil && kept.recorded == nil && kept.line == nil)
    }

    @Test func anAbandonedRequestIsKeptWithTheNameOfWhatWasMissing() throws {
        fixture.developerMode.isOn = true
        let heard = Heard(route: .siri, received: ["units": .number(4)])
        fixture.voice().abandoned(.dose(units: 4, kind: nil, time: nil), heard: heard, at: .kind)
        let kept = try #require(try fixture.keptRequests().first)
        #expect(kept.outcome == .abandoned && kept.request == "dose" && kept.missing == "kind" && kept.received == heard.received)
        #expect(try fixture.events(.insulin).isEmpty)
    }

    @Test func withDeveloperModeOffNoRequestIsKept() async throws {
        try await record(.dose(units: 4, kind: .bolus, time: nil))
        fixture.voice().abandoned(.glucose(value: nil, time: nil), heard: siri, at: .glucose)
        #expect(try fixture.keptRequests().isEmpty)
    }

    /// The deletion's own clean-up follows it, and leaves the undone request. One deleted in Records goes.
    @Test func anUndoneRequestStaysAndADeletedOneGoes() async throws {
        fixture.developerMode.isOn = true
        try await record(.dose(units: 4, kind: .bolus, time: nil))
        try await record(.activity(kind: .walk, minutes: nil, time: nil))
        let dose = try #require(try fixture.events(.insulin).first)
        #expect(try await fixture.voice().undoLast() != nil)
        try await fixture.deletion.delete(.rows(events: [dose.seq], readings: []))
        await fixture.deletion.settled()
        let kept = try fixture.keptRequests()
        #expect(kept.map(\.request) == ["activity"] && kept.map(\.outcome) == [.undone] && kept.map(\.record) == [nil])
    }

    @Test func anUndoThatFailsLeavesTheRequestRecorded() async throws {
        fixture.developerMode.isOn = true
        let dose = try await record(.dose(units: 4, kind: .bolus, time: nil))
        try fixture.refuseDeletes()
        await #expect(throws: (any Error).self) { try await fixture.voice().undoLast() }
        #expect(try fixture.keptRequests().map(\.record) == [dose.ref])
        #expect(try fixture.keptRequests().map(\.outcome) == [.recorded])
    }

    // MARK: Log lines (platform 2.5)

    @Test func theLogNamesTheRequestAndNoValueFoodOrWords() async throws {
        let lines = Mutex<[String]>([])
        let voice = fixture.voice(log: Log(category: "voice") { _, line in lines.withLock { $0.append(line) } })
        let intake = SpokenIntake(carbs: 48, name: "Muffin", match: muffin(100, stated: true), spoken: "a muffin")
        _ = try await voice.record(.intake(intake), heard: Heard(route: .siri, received: ["food": .string("a muffin")]))
        _ = try await voice.undoLast()
        _ = try? await voice.record(.dose(units: 61, kind: .bolus, time: nil), heard: Heard(route: .dictation, received: [:]))
        #expect(lines.withLock { $0 } == [
            "event=voice.request request=food route=siri", "event=voice.recorded request=food", "event=voice.undone",
            "event=voice.request request=dose route=dictation", "event=voice.failed request=dose",
        ])
    }
}
