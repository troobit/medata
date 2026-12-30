import Dosing
import FoodLookup
import Foundation
import GRDB
@testable import Medata
import MedataKit
import Navigation
import Records
import Testing
import Training
import Voice

/// What the tools work through (voice 1.1, 1.3, 2.5, 5.2): a complete request is written by the entry sheet's
/// writers, the line is read back from the stored row, and undo is a deletion.
@MainActor
final class VoiceServicesTests {
    private let fixture: EntryFixture
    private let suite = "VoiceServicesTests-\(UUID())"
    private let defaults: UserDefaults
    private let journal: VoiceJournal
    private let voice: VoiceServices
    private let kept: SpokenRequestStore
    private let start = EntryFixture.start
    private let heard = Heard(route: .siri, received: [:])

    /// A muffin of the table: 47.5 g of carbohydrate, 6.3 g of protein and 20.1 g of fat in 100 g.
    private static func muffin(grams: Double, stated: Bool) -> FoodMatch {
        let table = FoodSource(kind: .table, name: "CoFID 2021")
        return FoodMatch(
            food: "Muffin", figure: .per100Grams(47.5), protein: .per100Grams(6.3), fat: .per100Grams(20.1), source: table,
            amount: MatchedAmount(grams: grams, isStated: stated, source: stated ? nil : table)
        )
    }

    /// A lookup that gives one answer to every question.
    private struct FakeLookup: FoodLookingUp {
        let answer: FoodAnswer

        func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer] {
            questions.map { _ in answer }
        }
    }

    init() throws {
        let fixture = try EntryFixture()
        self.fixture = fixture
        let defaults = try #require(UserDefaults(suiteName: suite))
        self.defaults = defaults
        journal = VoiceJournal(defaults: defaults)
        let kept = SpokenRequestStore(storage: fixture.storage, developerMode: { true })
        self.kept = kept
        voice = Self.services(fixture, defaults: defaults, lookup: nil, kept: kept)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private static func services(
        _ fixture: EntryFixture, defaults: UserDefaults, lookup: (any FoodLookingUp)?, kept: SpokenRequestStore
    ) -> VoiceServices {
        let clock = fixture.clock
        let settings = VoiceSettings.Store(defaults: defaults)
        let data = VoiceData(
            settings: settings, journal: VoiceJournal(defaults: defaults),
            resolver: VoiceResolver(lookup: lookup, presets: fixture.presets, settings: settings, now: { clock.now })
        )
        var entry = fixture.services
        entry.product = { fixture.settings.read().product(for: $0) }
        let source = VoiceServices.Source(entry: entry, deletion: fixture.deletion, voice: data, kept: kept)
        return VoiceServices(router: AppRouter(), prefill: EntryPrefill()) { source }
    }

    private func count(_ table: String) throws -> Int {
        try fixture.storage.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table)") ?? 0 }
    }

    /// Every record of either table.
    private func records() throws -> Int {
        try count("event") + count("reading")
    }

    /// A basal dose due every day at the minute `minutes` after the start.
    private func schedule(minutesAhead minutes: Double, units: Int = 15) throws -> ScheduledDose {
        let time = Calendar.current.dateComponents([.hour, .minute], from: start + minutes * 60)
        let dose = ScheduledDose(minuteOfDay: (time.hour ?? 0) * 60 + (time.minute ?? 0), units: units, kind: .basal, isOn: true)
        try fixture.schedules.add(dose)
        return dose
    }

    /// Every stored field but the identity, which each draft makes anew.
    private func expectEqual(_ event: Event, _ hand: EventDraft, _ location: SourceLocation = #_sourceLocation) {
        #expect(event.type == hand.type, sourceLocation: location)
        #expect(event.time == hand.time, sourceLocation: location)
        #expect(event.value == hand.value, sourceLocation: location)
        #expect(event.kind == hand.kind, sourceLocation: location)
        #expect(event.mark == hand.mark, sourceLocation: location)
        #expect(event.detail == hand.detail, sourceLocation: location)
    }

    // MARK: A dose (1.1, 1.3)

    @Test func aDoseIsOneInsulinEventAsTheSheetWritesIt() async throws {
        let recorded = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)

        let stored = try fixture.events(.insulin)
        let event = try #require(stored.first)
        #expect(stored.count == 1)
        #expect(try records() == 1)
        expectEqual(event, try HandEntry.insulin(units: 4, kind: .bolus, product: "Fiasp", time: start, now: start))
        #expect(recorded.ref == .event(event.id))
        #expect(recorded.line == "4 units bolus, \(EventText.time(start))")
        #expect(recorded.line == EventText.spoken(event))
        #expect(recorded.question == nil)
        #expect(try count("dose_snapshot") == 0, "a spoken dose has no calculation")
        #expect(journal.newestFirst() == [recorded.ref])
    }

    @Test func aBasalDoseKeepsItsKindItsUnitsAndItsOwnProductName() async throws {
        let recorded = try await voice.record(.dose(units: 12, kind: .basal, time: nil), heard: heard)

        let event = try #require(try fixture.events(.insulin).first)
        #expect(event.value == 12)
        #expect(event.kind == "basal")
        #expect(event.product == "Lantus")
        #expect(recorded.line == "12 units basal, \(EventText.time(start))")
    }

    @Test func aDoseAtATimeSaidIsStoredAtThatTime() async throws {
        let said = start - 20 * 60
        let recorded = try await voice.record(.dose(units: 4, kind: .bolus, time: said), heard: heard)

        #expect(try fixture.events(.insulin).map(\.time) == [said])
        #expect(recorded.line == "4 units bolus, \(EventText.time(said))")
    }

    @Test func theRecordNamedIsTheDoseJustWrittenAndNotAnEarlierOneLikeIt() async throws {
        let first = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)
        let second = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)

        let stored = try fixture.events(.insulin)
        #expect(stored.count == 2)
        #expect(first.ref == .event(stored[0].id))
        #expect(second.ref == .event(stored[1].id))
        #expect(journal.newestFirst() == [second.ref, first.ref])
    }

    @Test func aDoseInsideAScheduledDosesWindowLogsIt() async throws {
        let dose = try schedule(minutesAhead: 30)

        let recorded = try await voice.record(.dose(units: 15, kind: .basal, time: nil), heard: heard)

        #expect(recorded.question == nil)
        #expect(try count("insulin_schedule_link") == 1)
        let logged = try #require(fixture.schedules.all().first { $0.id == dose.id })
        #expect(ScheduleClock.outstanding(logged, now: fixture.clock.now, zone: .current) == nil)
    }

    @Test func aDoseTwoHoursBeforeAScheduledDoseReturnsTheQuestion() async throws {
        let dose = try schedule(minutesAhead: 120)

        let recorded = try await voice.record(.dose(units: 15, kind: .basal, time: nil), heard: heard)

        let question = try #require(recorded.question)
        #expect(question.occurrence.schedule == dose.id)
        #expect(recorded.ref == .event(question.dose))
        #expect(question.text == "Is this your \(EventText.time(start + 7200)) basal?")
        #expect(try count("insulin_schedule_link") == 0, "nothing is logged until the question is answered")
    }

    @Test func aDoseOutsideItsRangeWritesNothing() async throws {
        for units in [0, 61] {
            await #expect(throws: EntryError.self) {
                try await self.voice.record(.dose(units: units, kind: .bolus, time: nil), heard: self.heard)
            }
        }
        await #expect(throws: EntryError.self) {
            try await self.voice.record(.dose(units: 4, kind: .bolus, time: self.start + 60), heard: self.heard)
        }
        #expect(try records() == 0)
        #expect(journal.newestFirst().isEmpty)
    }

    // MARK: An intake (2.1 to 2.5, 9.3)

    @Test func aStatedFigureIsOneIntakeOfThatFigure() async throws {
        let recorded = try await voice.record(.intake(SpokenIntake(carbs: 40, name: "pasta")), heard: heard)

        let event = try #require(try fixture.events(.intake).first)
        var hand = try HandEntry.intake(carbs: 40, time: start, now: start)
        hand.detail[IntakeKey.food] = .string("pasta")
        #expect(try records() == 1)
        expectEqual(event, hand)
        #expect(event.mark == HandEntry.manual)
        #expect(recorded.ref == .event(event.id))
        #expect(recorded.line == "40 g carbohydrate, \(EventText.time(start))")
        #expect(recorded.line == EventText.spoken(event))
        #expect(recorded.question == nil)
    }

    @Test func aFoodWithItsAmountSaidStoresTheLookupsFiguresAndSaysItsWeightAndSource() async throws {
        let match = Self.muffin(grams: 160, stated: true)
        let voice = Self.services(fixture, defaults: defaults, lookup: FakeLookup(answer: .match(match)), kept: kept)
        let resolution = try await voice.resolver().resolve(.food(phrase: "160 grams of muffin", place: nil, time: nil))
        guard case .complete(let understood) = resolution else {
            Issue.record("the food did not resolve: \(resolution)")
            return
        }

        let recorded = try await voice.record(understood, heard: heard)

        let event = try #require(try fixture.events(.intake).first)
        var hand = try HandEntry.intake(carbs: 76, protein: 10, fat: 32, time: start, now: start)
        hand.detail[IntakeKey.spoken] = .string("160 grams of muffin")
        hand.detail[IntakeKey.food] = .string("Muffin")
        #expect(try records() == 1)
        expectEqual(event, hand)
        #expect(recorded.line == "Muffin, 160 g: 76 g carbohydrate, CoFID 2021")
    }

    @Test func aFoodWithNoAmountSaidSaysItsUsualServing() async throws {
        let match = Self.muffin(grams: 100, stated: false)
        let voice = Self.services(fixture, defaults: defaults, lookup: FakeLookup(answer: .match(match)), kept: kept)
        guard case .complete(let understood) = try await voice.resolver().resolve(.food(phrase: "a muffin", place: nil, time: nil)) else {
            Issue.record("the food did not resolve")
            return
        }

        let recorded = try await voice.record(understood, heard: heard)

        #expect(try fixture.events(.intake).map(\.value) == [48])
        #expect(recorded.line == "Muffin, 100 g (usual serving): 48 g carbohydrate, CoFID 2021")
    }

    @Test func aFoodsLineStatesTheStoredCarbohydrateAndEndsWithATimeThatWasSaid() async throws {
        let said = start - 45 * 60
        let intake = SpokenIntake(carbs: 76, name: "Muffin", match: Self.muffin(grams: 160, stated: true), spoken: "muffin", time: said)

        let recorded = try await voice.record(.intake(intake), heard: heard)

        #expect(try fixture.events(.intake).map(\.time) == [said])
        #expect(recorded.line == "Muffin, 160 g: 76 g carbohydrate, CoFID 2021, \(EventText.time(said))")
    }

    @Test func aQuickAddSaidByNameIsStoredAsATapOnItIs() async throws {
        let intake = SpokenIntake(carbs: 17, alcohol: 2.2, name: "A pint", mark: HandEntry.quickAdd, spoken: "a pint")

        let recorded = try await voice.record(.intake(intake), heard: heard)

        let event = try #require(try fixture.events(.intake).first)
        var hand = try HandEntry.intake(carbs: 17, alcohol: 2.2, mark: HandEntry.quickAdd, time: start, now: start)
        hand.detail[IntakeKey.spoken] = .string("a pint")
        hand.detail[IntakeKey.food] = .string("A pint")
        expectEqual(event, hand)
        #expect(recorded.line == "A pint: 17 g carbohydrate, quick add")

        let said = start - 600
        var earlier = intake
        earlier.time = said
        #expect(try await voice.record(.intake(earlier), heard: heard).line == "A pint: 17 g carbohydrate, quick add, \(EventText.time(said))")
    }

    @Test func aFoodOfNoCarbohydrateWithProteinIsRecorded() async throws {
        let recorded = try await voice.record(.intake(SpokenIntake(carbs: 0, protein: 31, fat: 4, name: "Chicken breast")), heard: heard)

        let event = try #require(try fixture.events(.intake).first)
        #expect(event.value == 0)
        #expect(event.protein == 31)
        #expect(event.fat == 4)
        #expect(recorded.line == "0 g carbohydrate, \(EventText.time(start))")
    }

    @Test func aFoodOfNoCarbohydrateProteinOrFatThrowsAndWritesNothing() async throws {
        for intake in [SpokenIntake(carbs: 0, name: "Water"), SpokenIntake(carbs: 0, protein: 0, fat: 0, name: "Tea")] {
            await #expect(throws: EntryError.self) {
                try await self.voice.record(.intake(intake), heard: self.heard)
            }
        }
        #expect(try records() == 0)
        #expect(journal.newestFirst().isEmpty)
    }

    @Test func withNoLookupASpokenFoodNeedsItsCarbohydrate() async throws {
        let resolution = try await voice.resolver().resolve(.food(phrase: "a muffin", place: nil, time: nil))
        #expect(resolution == .needs(.carbohydrate(food: "muffin")))
    }

    // MARK: A reading and an activity (4.1, 4.2)

    @Test func aGlucoseValueIsOneReadingAsTheSheetWritesIt() async throws {
        let recorded = try await voice.record(.glucose(value: 6.4, time: nil), heard: heard)

        let stored = try fixture.readings()
        let reading = try #require(stored.first)
        let hand = try HandEntry.glucose(value: 6.4, time: start, now: start)
        #expect(stored.count == 1)
        #expect(try records() == 1)
        #expect(reading.value == hand.value)
        #expect(reading.kind == hand.kind)
        #expect(reading.mark == hand.mark)
        #expect(reading.time == hand.time)
        #expect(recorded.ref == .reading(reading.seq))
        #expect(recorded.line == "6.4 mmol/L, \(EventText.time(start))")
        #expect(recorded.line == EventText.spoken(reading))
        #expect(journal.newestFirst() == [recorded.ref])
    }

    @Test func anActivityIsOneActivityEventAsTheSheetWritesIt() async throws {
        let walk = try await voice.record(.activity(kind: .walk, minutes: 30, time: nil), heard: heard)
        let swim = try await voice.record(.activity(kind: .swim, minutes: nil, time: nil), heard: heard)

        let stored = try fixture.events(.activity)
        #expect(stored.count == 2)
        expectEqual(stored[0], try HandEntry.activity(kind: .walk, minutes: 30, time: start, now: start))
        expectEqual(stored[1], try HandEntry.activity(kind: .swim, minutes: nil, time: start, now: start))
        #expect(walk.line == "Walk, 30 min, \(EventText.time(start))")
        #expect(swim.line == "Swim, \(EventText.time(start))")
        #expect(walk.ref == .event(stored[0].id))
    }

    // MARK: A write that fails (1.3)

    @Test func aWriteThatThrowsGivesNoLineAndNoJournalEntry() async throws {
        try fixture.breakWrites()
        let requests: [Understood] = [
            .dose(units: 4, kind: .bolus, time: nil), .intake(SpokenIntake(carbs: 40)), .glucose(value: 6.4, time: nil),
            .activity(kind: .walk, minutes: 30, time: nil),
        ]
        for request in requests {
            await #expect(throws: (any Error).self) {
                try await self.voice.record(request, heard: self.heard)
            }
        }
        #expect(journal.newestFirst().isEmpty)
    }

    @Test func withNoDataNothingIsRecordedOrResolved() async throws {
        let closed = VoiceServices(router: AppRouter(), prefill: EntryPrefill()) { nil }

        await #expect(throws: VoiceFailure.self) {
            try await closed.record(.dose(units: 4, kind: .bolus, time: nil), heard: self.heard)
        }
        #expect(throws: VoiceFailure.self) { try closed.resolver() }
        await #expect(throws: VoiceFailure.self) { try await closed.undoLast() }
        #expect(try records() == 0)
    }

    // MARK: What developer mode keeps (7.2)

    /// Every kept request, oldest first as they were written.
    private func requests() throws -> [SpokenRequestRecord] {
        let folder = fixture.storage.developer.appending(path: "spoken", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .map { try SpokenRequestRecord(json: Data(contentsOf: $0)) }
    }

    @Test func aRecordedDoseIsKeptWithWhatWasReceivedWhatWasStoredAndTheLine() async throws {
        let heard = Heard(route: .siri, received: ["units": .number(4), "kind": .string("bolus")])
        let recorded = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)

        let kept = try #require(try requests().first)
        #expect(try requests().count == 1)
        #expect(kept.at == start && kept.route == .siri && kept.request == "dose" && kept.received == heard.received)
        #expect(kept.recorded == .init(value: 4, kind: "bolus", time: start) && kept.line == recorded.line && kept.record == recorded.ref)
        #expect(kept.outcome == .recorded && kept.matched == nil && kept.missing == nil)
    }

    @Test func aRecordedReadingIsKeptWithItsReading() async throws {
        let recorded = try await voice.record(.glucose(value: 6.4, time: start - 600), heard: Heard(route: .dictation, received: ["text": .string("glucose 6.4")]))

        let kept = try #require(try requests().first)
        #expect(kept.route == .dictation && kept.request == "glucose" && kept.received == ["text": .string("glucose 6.4")])
        #expect(kept.recorded == .init(value: 6.4, kind: "bgl", time: start - 600) && kept.record == recorded.ref && kept.line == recorded.line)
    }

    @Test func aRecordedFoodIsKeptWithTheFoodAndSourceMatched() async throws {
        let intake = SpokenIntake(carbs: 76, protein: 10, fat: 32, name: "Muffin", match: Self.muffin(grams: 160, stated: true), spoken: "160 grams of muffin")
        let recorded = try await voice.record(.intake(intake), heard: Heard(route: .siri, received: ["food": .string("160 grams of muffin")]))

        let kept = try #require(try requests().first)
        #expect(kept.request == "food" && kept.received == ["food": .string("160 grams of muffin")])
        #expect(kept.matched == .init(food: "Muffin", source: "CoFID 2021", sourceKind: "table", grams: 160, amountSaid: true))
        #expect(kept.recorded?.value == 76 && kept.recorded?.time == start && kept.line == recorded.line && kept.record == recorded.ref)

        let usual = SpokenIntake(carbs: 48, name: "Muffin", match: Self.muffin(grams: 100, stated: false), spoken: "a muffin")
        _ = try await voice.record(.intake(usual), heard: heard)
        #expect(try requests().contains { $0.matched?.grams == 100 && $0.matched?.amountSaid == false })
    }

    /// What `EntryServices.afterSpokenSave` is given by the shell (6.2): the record joins the list undo works
    /// back through, and its request is kept with the route `dictation`.
    @Test func aRecordSavedFromDictationIsNotedAsVoicesAndCanBeUndone() async throws {
        var entry = fixture.services
        entry.afterSpokenSave = { [voice] in voice.noted($0, heard: $1) }
        let item = SpokenEntryModel.Item(
            id: UUID(), request: .dose(units: 4, kind: .bolus, time: nil), resolution: .complete(.dose(units: 4, kind: .bolus, time: nil)),
            words: "4 units bolus"
        )
        let configuration = try #require(EntryConfiguration(spoken: item, heard: "4 units bolus"))
        try await InsulinFormModel(configuration: configuration, services: entry).save()
        let dose = try #require(try fixture.events(.insulin).first)
        #expect(journal.newestFirst() == [.event(dose.id)])
        #expect(defaults.string(forKey: "voice.recorded")?.contains(dose.id.uuidString) == true)

        let kept = try #require(try requests().first)
        #expect(kept.route == .dictation && kept.request == "dose" && kept.received == ["text": .string("4 units bolus")])
        #expect(kept.recorded == .init(value: 4, kind: "bolus", time: start) && kept.record == .event(dose.id) && kept.outcome == .recorded)
        #expect(kept.line == EventText.spoken(dose))

        // A dictated food is named `food`, and a reading is noted by its row.
        let muffin = SpokenEntryModel.Item(
            id: UUID(), request: .food(phrase: "a muffin", place: nil, time: nil),
            resolution: .complete(.intake(SpokenIntake(carbs: 48, name: "Muffin", match: Self.muffin(grams: 100, stated: false), spoken: "a muffin"))),
            words: "a muffin"
        )
        let amount = EntryFormModel<CarbohydrateAmount>(
            configuration: try #require(EntryConfiguration(spoken: muffin, heard: "a muffin")), services: entry
        )
        guard case .event(let intake) = try await amount.save() else { throw VoiceFailure.notStored }
        #expect(journal.newestFirst() == [.event(intake.id), .event(dose.id)])
        #expect(try requests().contains { $0.request == "food" && $0.record == .event(intake.id) })

        // Undo by voice reaches it (Q18).
        #expect(try await voice.undoLast()?.ref == .event(intake.id))
        #expect(try fixture.events(.intake).isEmpty)
    }

    @Test func aWriteThatThrowsKeepsTheRequestAsFailed() async throws {
        try fixture.breakWrites()
        let heard = Heard(route: .siri, received: ["units": .number(4), "kind": .string("bolus")])
        await #expect(throws: (any Error).self) {
            try await self.voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)
        }

        let kept = try #require(try requests().first)
        #expect(try requests().count == 1)
        #expect(kept.outcome == .failed && kept.request == "dose" && kept.received == heard.received)
        #expect(kept.record == nil && kept.recorded == nil && kept.line == nil)
    }

    @Test(arguments: [
        (SpokenRequest.dose(units: 4, kind: nil, time: nil), Missing.kind, "dose", "kind"),
        (.dose(units: nil, kind: .bolus, time: nil), .units, "dose", "units"),
        (.glucose(value: nil, time: nil), .glucose, "glucose", "value"),
        (.activity(kind: nil, minutes: 30, time: nil), .activityKind, "activity", "kind"),
        (.carbohydrate(grams: nil, name: nil, time: nil), .carbohydrate(food: ""), "carbohydrate", "grams"),
        (.food(phrase: "a zzzz", place: nil, time: nil), .carbohydrate(food: "zzzz"), "food", "grams"),
        (.food(phrase: "a muffin", place: nil, time: "tomorrow"), .time(said: "tomorrow"), "food", "time"),
    ])
    func anAbandonedRequestIsKeptWithTheNameOfTheMissingValue(request: SpokenRequest, missing: Missing, name: String, value: String) throws {
        let heard = Heard(route: .siri, received: ["units": .number(4)])
        voice.abandoned(request, heard: heard, at: missing)

        let kept = try #require(try requests().first)
        #expect(try requests().count == 1 && records() == 0)
        #expect(kept.outcome == .abandoned && kept.request == name && kept.missing == value && kept.received == heard.received)
        #expect(kept.record == nil && kept.recorded == nil && kept.at == start)
    }

    @Test func undoMarksTheKeptRequestUndoneAndItOutlivesTheCleanUp() async throws {
        let dose = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)
        let walk = try await voice.record(.activity(kind: .walk, minutes: 30, time: nil), heard: heard)

        _ = try await voice.undo(dose.ref)
        kept.cleanUp()

        let requests = try requests()
        #expect(requests.count == 2)
        let undone = try #require(requests.first { $0.request == "dose" })
        #expect(undone.outcome == .undone && undone.record == nil && undone.line == dose.line && undone.recorded?.value == 4)
        #expect(requests.first { $0.request == "activity" }?.record == walk.ref)
    }

    @Test func anUndoThatFailsLeavesTheKeptRequestAsRecorded() async throws {
        let dose = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)
        try fixture.refuseDeletes()

        await #expect(throws: (any Error).self) { try await self.voice.undoLast() }

        let kept = try #require(try requests().first)
        #expect(kept.outcome == .recorded && kept.record == dose.ref)
    }

    @Test func withDeveloperModeOffNothingIsKeptAndTheRecordIsWritten() async throws {
        let off = SpokenRequestStore(storage: fixture.storage, developerMode: { false })
        let voice = Self.services(fixture, defaults: defaults, lookup: nil, kept: off)

        let dose = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)
        voice.abandoned(.dose(units: nil, kind: nil, time: nil), heard: heard, at: .units)
        #expect(try await voice.undo(dose.ref)?.line == dose.line)

        #expect(try requests().isEmpty && records() == 0)
    }

    // MARK: Undo (5.2)

    @Test func undoLastRemovesTheNewestAndReturnsItsLine() async throws {
        let dose = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)
        let reading = try await voice.record(.glucose(value: 6.4, time: nil), heard: heard)

        let undone = try await voice.undoLast()

        #expect(undone?.ref == reading.ref)
        #expect(undone?.line == reading.line)
        #expect(try fixture.readings().isEmpty)
        #expect(try fixture.events(.insulin).count == 1)
        #expect(journal.newestFirst() == [dose.ref])
    }

    @Test func undoLastTwiceRemovesTwoAndThenThereIsNothing() async throws {
        let dose = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)
        let intake = try await voice.record(.intake(SpokenIntake(carbs: 40)), heard: heard)

        #expect(try await voice.undoLast()?.line == intake.line)
        #expect(try await voice.undoLast()?.line == dose.line)
        #expect(try records() == 0)
        #expect(try await voice.undoLast() == nil)
        #expect(journal.newestFirst().isEmpty)
    }

    @Test func undoLastSkipsARecordDeletedMeanwhile() async throws {
        let dose = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)
        _ = try await voice.record(.glucose(value: 6.4, time: nil), heard: heard)
        let reading = try #require(try fixture.readings().first)
        try await fixture.deletion.delete(.rows(events: [], readings: [reading.seq]))

        let undone = try await voice.undoLast()

        #expect(undone?.ref == dose.ref)
        #expect(undone?.line == dose.line)
        #expect(try records() == 0)
        #expect(journal.newestFirst().isEmpty, "the entry it passed is dropped")
    }

    @Test func undoLastLeavesARecordVoiceDidNotWrite() async throws {
        try fixture.insert(try HandEntry.intake(carbs: 30, time: start, now: start))

        #expect(try await voice.undoLast() == nil)
        #expect(try records() == 1)
    }

    @Test func anUndoneDoseLeavesTheScheduledDoseItLoggedAsLogged() async throws {
        let dose = try schedule(minutesAhead: 30)
        _ = try await voice.record(.dose(units: 15, kind: .basal, time: nil), heard: heard)

        #expect(try await voice.undoLast() != nil)

        #expect(try fixture.events(.insulin).isEmpty)
        let logged = try #require(fixture.schedules.all().first { $0.id == dose.id })
        #expect(ScheduleClock.outstanding(logged, now: fixture.clock.now, zone: .current) == nil)
    }

    @Test func undoRemovesTheRecordNamedAndNoOther() async throws {
        let dose = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)
        let walk = try await voice.record(.activity(kind: .walk, minutes: 30, time: nil), heard: heard)

        let undone = try await voice.undo(dose.ref)

        #expect(undone?.line == dose.line)
        #expect(try fixture.events(.insulin).isEmpty)
        #expect(try fixture.events(.activity).count == 1)
        #expect(journal.newestFirst() == [walk.ref])
        #expect(try await voice.undo(dose.ref) == nil, "a record already removed")
    }

    @Test func anUndoThatFailsKeepsTheRecordAndItsPlaceInTheList() async throws {
        let dose = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)
        try fixture.refuseDeletes()

        await #expect(throws: (any Error).self) { try await self.voice.undoLast() }

        #expect(try fixture.events(.insulin).count == 1)
        #expect(journal.newestFirst() == [dose.ref])
    }

    // MARK: A quick add from a record (9.1, 9.2)

    /// A stored intake as voice writes one, with its name where it has one.
    @discardableResult
    private func intake(
        _ carbs: Int, protein: Int? = nil, fat: Int? = nil, alcohol: Double? = nil, food: String?, at time: Date? = nil
    ) throws -> Event {
        var draft = try HandEntry.intake(carbs: carbs, protein: protein, fat: fat, alcohol: alcohol, time: time ?? start, now: start)
        draft.detail[IntakeKey.food] = food.map { .string($0) }
        return try fixture.insert(draft)
    }

    /// A stored meal as its event summarises it: the displayed total and the foods' names.
    @discardableResult
    private func meal(_ total: Double?, foods: [String], at time: Date? = nil) throws -> Event {
        try fixture.insert(EventDraft(
            type: .meal, time: time ?? start, value: total, detail: ["plate_g": .number(214), "foods": .array(foods.map { .string($0) })]
        ))
    }

    @Test func aQuickAddFromANamedIntakeHasItsNameAndItsFourFigures() async throws {
        let event = try intake(48, protein: 6, fat: 20, alcohol: 1.5, food: "Muffin")
        let before = fixture.presets.all()

        let preset = try await voice.saveQuickAdd(from: .event(event.id), name: nil)

        #expect(preset.name == "Muffin")
        #expect(preset.carbs == 48)
        #expect(preset.protein == 6)
        #expect(preset.fat == 20)
        #expect(preset.alcohol == 1.5)
        #expect(fixture.presets.all().filter { !before.contains($0) } == [preset])
        #expect(preset.id != event.id, "the preset names no record")
        #expect(try fixture.events(.intake) == [event], "the record is as it was")
    }

    @Test func aQuickAddFromAnIntakeOfNoCarbohydrateWithFatIsSaved() async throws {
        let event = try intake(0, fat: 12, food: "Cheese")

        let preset = try await voice.saveQuickAdd(from: .event(event.id), name: nil)

        #expect(preset == Preset(id: preset.id, name: "Cheese", carbs: 0, fat: 12))
        #expect(fixture.presets.all().contains(preset))
    }

    @Test func anIntakeWithNoNameNeedsOneAndIsSavedUnderTheNameGiven() async throws {
        let event = try intake(30, food: nil)
        let before = fixture.presets.all()

        await #expect(throws: QuickAddError.needsName) { try await self.voice.saveQuickAdd(from: .event(event.id), name: nil) }
        #expect(fixture.presets.all() == before)

        let preset = try await voice.saveQuickAdd(from: .event(event.id), name: "Toast")
        #expect(preset == Preset(id: preset.id, name: "Toast", carbs: 30))
        #expect(fixture.presets.all().contains(preset))
    }

    @Test func aNameGivenIsUsedInPlaceOfTheRecordsOwn() async throws {
        let event = try intake(48, food: "Muffin")

        #expect(try await voice.saveQuickAdd(from: .event(event.id), name: "Morning muffin").name == "Morning muffin")
    }

    @Test func aQuickAddFromAMealTakesItsDisplayedTotalNoMacrosAndTheNameOfItsFoods() async throws {
        let event = try meal(47, foods: ["White rice, boiled", "Chicken", "Peas", "Gravy"])

        let preset = try await voice.saveQuickAdd(from: .event(event.id), name: nil)

        #expect(preset == Preset(id: preset.id, name: "White rice + Chicken +2", carbs: 47))
        #expect(fixture.presets.all().contains(preset))
        #expect(preset.id != event.id, "the preset names no record")
    }

    @Test func aMealWithNoTotalGivesNoQuickAdd() async throws {
        let event = try meal(nil, foods: ["White rice"])
        let before = fixture.presets.all()

        await #expect(throws: EntryError.outOfRange) { try await self.voice.saveQuickAdd(from: .event(event.id), name: nil) }
        #expect(fixture.presets.all() == before)
    }

    @Test func withNoRecordNamedTheLatestMealOrIntakeIsTaken() async throws {
        try intake(20, food: "Apple", at: start - 1200)
        try meal(47, foods: ["White rice"], at: start - 600)
        // Newer, and neither a meal nor an intake.
        _ = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)
        _ = try await voice.record(.glucose(value: 6.2, time: nil), heard: heard)

        let latest = try await voice.saveQuickAdd(from: nil, name: nil)
        #expect(latest == Preset(id: latest.id, name: "White rice", carbs: 47))

        try intake(33, food: "Banana", at: start - 300)
        let preset = try await voice.saveQuickAdd(from: nil, name: nil)
        #expect(preset.name == "Banana")
        #expect(preset.carbs == 33)
    }

    @Test func withNoMealOrIntakeStoredThereIsNoRecordToSave() async throws {
        let dose = try await voice.record(.dose(units: 4, kind: .bolus, time: nil), heard: heard)
        let before = fixture.presets.all()

        await #expect(throws: QuickAddError.noRecord) { try await self.voice.saveQuickAdd(from: nil, name: "Dose") }
        await #expect(throws: QuickAddError.noRecord) { try await self.voice.saveQuickAdd(from: dose.ref, name: "Dose") }
        await #expect(throws: QuickAddError.noRecord) { try await self.voice.saveQuickAdd(from: .event(UUID()), name: "Gone") }
        #expect(fixture.presets.all() == before)
    }

    @Test(arguments: [String(repeating: "a", count: 41), "", "  "])
    func aNameAPresetMayNotHaveThrowsAndSavesNothing(name: String) async throws {
        let event = try intake(48, food: "Muffin")
        let before = fixture.presets.all()

        await #expect(throws: EntryError.outOfRange) { try await self.voice.saveQuickAdd(from: .event(event.id), name: name) }
        #expect(fixture.presets.all() == before)
    }

    @Test func aNameOfFortyCharactersIsSaved() async throws {
        let event = try intake(48, food: "Muffin")
        let forty = String(repeating: "a", count: 40)

        #expect(try await voice.saveQuickAdd(from: .event(event.id), name: forty).name == forty)
    }
}
