import AppIntents
import FoodLookup
import Foundation
@testable import Medata
import Navigation
import Records
import Testing
import Training
import Voice

/// The tools Siri and the Shortcuts app record through (voice sections 1, 2 and 4; 5.2, 9.2, 10.4). What the system
/// is told of each is read from the app's own metadata and held to `Requests.json`; what each does is its `run`,
/// over a database of the test's own.
@MainActor
final class RecordingToolTests {
    private let fixture: EntryFixture
    private let suite = "RecordingToolTests-\(UUID())"
    private let defaults: UserDefaults
    private let start = EntryFixture.start
    private var time: String { EventText.time(start) }

    /// A muffin of the table: 47.5 g of carbohydrate, 6.3 g of protein and 20.1 g of fat in 100 g, of which a usual serving is 100 g.
    private static let muffin: FoodMatch = {
        let table = FoodSource(kind: .table, name: "CoFID 2021")
        return FoodMatch(
            food: "Muffin", figure: .per100Grams(47.5), protein: .per100Grams(6.3), fat: .per100Grams(20.1), source: table,
            amount: MatchedAmount(grams: 100, isStated: false, source: table)
        )
    }()

    /// A lookup that gives one answer to every question.
    private struct FakeLookup: FoodLookingUp {
        let answer: FoodAnswer

        func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer] {
            questions.map { _ in answer }
        }
    }

    init() throws {
        fixture = try EntryFixture()
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// What the tools work through, over the fixture's database, with the app's lookup as given.
    private func voice(lookup: (any FoodLookingUp)? = nil) -> VoiceServices {
        let (fixture, clock) = (fixture, fixture.clock)
        let settings = VoiceSettings.Store(defaults: defaults)
        let data = VoiceData(
            settings: settings, journal: VoiceJournal(defaults: defaults),
            resolver: VoiceResolver(lookup: lookup, presets: fixture.presets, settings: settings, now: { clock.now })
        )
        var entry = fixture.services
        entry.product = { fixture.settings.read().product(for: $0) }
        let kept = SpokenRequestStore(storage: fixture.storage, developerMode: { false })
        let source = VoiceServices.Source(entry: entry, deletion: fixture.deletion, voice: data, kept: kept)
        return VoiceServices(router: AppRouter(), prefill: EntryPrefill()) { source }
    }

    private func records() throws -> Int {
        try fixture.storage.database.read { db in
            try (Int.fetchOne(db, sql: "SELECT count(*) FROM event") ?? 0) + (Int.fetchOne(db, sql: "SELECT count(*) FROM reading") ?? 0)
        }
    }

    private func line(of outcome: ToolOutcome) -> String? {
        if case .recorded(let recorded) = outcome { recorded.line } else { nil }
    }

    // MARK: What the system is told (10.4, 1.1, 10.2)

    private struct Metadata: Decodable {
        var actions: [String: Action]
        var enums: [Enumeration]

        struct Text: Decodable { var key: String }
        struct Action: Decodable {
            var title: Text
            var descriptionMetadata: Description?
            var parameters: [Parameter]
            var supportedModes: Int
            var actionConfiguration: Configuration?
            var isDiscoverable: Bool
            var systemProtocols: [String]

            struct Description: Decodable { var descriptionText: Text }
            struct Configuration: Decodable { var actionSummary: Summary? }
            struct Summary: Decodable {}
        }
        struct Parameter: Decodable {
            var name: String
            var title: Text
            var parameterDescription: Text?
            /// Keys and their values in turn, as the system writes a dictionary.
            var typeSpecificMetadata: [Entry]
            var valueType: ValueType

            struct ValueType: Decodable {
                var linkEnumeration: Wrapped<Named>?
                struct Named: Decodable { var identifier: String }
            }
            struct Wrapped<Value: Decodable>: Decodable { var wrapper: Value }
            enum Entry: Decodable {
                case key(String), number(Double), other

                init(from decoder: any Decoder) throws {
                    struct Number: Decodable { var double: Wrapped<Double>? }
                    let container = try decoder.singleValueContainer()
                    if let key = try? container.decode(String.self) {
                        self = .key(key)
                    } else {
                        self = (try? container.decode(Number.self))?.double.map { .number($0.wrapper) } ?? .other
                    }
                }
            }

            /// The least and greatest value the system takes, where the tool gives a range.
            var range: [Double]? {
                func bound(_ name: String) -> Double? {
                    guard let index = typeSpecificMetadata.firstIndex(where: { if case .key(name) = $0 { true } else { false } }),
                        typeSpecificMetadata.indices.contains(index + 1), case .number(let value) = typeSpecificMetadata[index + 1]
                    else { return nil }
                    return value
                }
                guard let lower = bound("LNValueTypeMetadataKeyNumberLowerBound"), let upper = bound("LNValueTypeMetadataKeyNumberUpperBound") else { return nil }
                return [lower, upper]
            }
        }
        struct Enumeration: Decodable {
            var identifier: String
            var cases: [Case]

            struct Case: Decodable {
                var identifier: String
                var displayRepresentation: Display
                struct Display: Decodable {
                    var title: Text
                    var synonyms: [Text]
                }
            }
        }

        /// What the build wrote for the system to read, in the app the tests run in.
        static func ofTheApp() throws -> Metadata {
            let file = try #require(Bundle.main.url(forResource: "extract", withExtension: "actionsdata", subdirectory: "Metadata.appintents"))
            return try JSONDecoder().decode(Metadata.self, from: Data(contentsOf: file))
        }
    }

    /// The requests that record, undo or save: each has a tool, where one that only opens a page has a launcher.
    private nonisolated static let recording = RequestCatalogue.bundled.requests.filter { $0.title != nil }

    @Test func theDescriptionHoldsTheSevenRequestsThatHaveATool() {
        #expect(Self.recording.map(\.request) == ["dose", "food", "carbohydrate", "glucose", "activity", "undo", "save quick add"])
    }

    /// Voice settings tells the user which action to add and which value to leave open (10.2).
    @Test(arguments: VoiceShortcut.allCases)
    func theStepsOfAShortcutNameAToolOneOfItsValuesAndItsQuestion(_ shortcut: VoiceShortcut) throws {
        let described = try #require(Self.recording.first { $0.title == shortcut.action }, "no tool titled \(shortcut.action)")
        let value = try #require(described.values.first { $0.title == shortcut.value }, "no value titled \(shortcut.value)")
        #expect(shortcut.exchange.hasPrefix("“\(value.ask)”"))
        #expect(!value.ask.isEmpty)
    }

    @Test(arguments: recording.map(\.request))
    func eachRequestHasAToolWordedAsTheDescriptionWordsIt(_ name: String) throws {
        let metadata = try Metadata.ofTheApp()
        let described = try #require(RequestCatalogue.bundled.described(name))
        let tool = try #require(metadata.actions.values.first { $0.title.key == described.title }, "no tool titled \(described.title ?? "")")
        #expect(tool.descriptionMetadata?.descriptionText.key == described.description)
        #expect(tool.systemProtocols.contains("com.apple.link.systemProtocol.ToolIntent"), "it is a tool")
        #expect(tool.isDiscoverable)
        #expect(tool.supportedModes == 1, "it runs in the background and opens nothing (1.1)")
        #expect(tool.parameters.map(\.name) == described.values.map(\.name))
        #expect(tool.parameters.isEmpty || tool.actionConfiguration?.actionSummary != nil, "it reads as a sentence in Shortcuts (10.2)")

        for (parameter, value) in zip(tool.parameters, described.values) {
            #expect(parameter.title.key == value.title, "\(name).\(value.name)")
            #expect(parameter.parameterDescription?.key == value.description, "\(name).\(value.name)")
            #expect(parameter.range == value.range, "\(name).\(value.name): a range that differed would take a value the save refuses")
            #expect(!Ask.question(name, value.name).isEmpty)
            #expect(Ask.question(name, value.name) == value.ask)

            guard let options = value.options else {
                #expect(parameter.valueType.linkEnumeration == nil)
                continue
            }
            let identifier = try #require(parameter.valueType.linkEnumeration?.wrapper.identifier)
            let cases = try #require(metadata.enums.first { $0.identifier == identifier }).cases
            #expect(Set(cases.map(\.identifier)) == Set(options.keys))
            for kind in cases {
                let said = [kind.displayRepresentation.title.key.lowercased()] + kind.displayRepresentation.synonyms.map(\.key)
                #expect(Set(said) == Set((options[kind.identifier] ?? []) + (value.heardAs?[kind.identifier] ?? [])), "\(kind.identifier)")
            }
        }
    }

    /// Only the lookup may supply a food's carbohydrate or weight, so the tool has nowhere to put one (Q13).
    @Test func theFoodToolHasNoValueForAFigure() throws {
        let food = try #require(Metadata.ofTheApp().actions["RecordFoodIntent"])
        #expect(food.parameters.map(\.name) == ["food", "place", "time"])
    }

    @Test func theKindsSpokenAreTheKindsRecorded() {
        #expect(InsulinKindSpoken.allCases.compactMap(\.kind) == [.bolus, .basal])
        #expect(ActivityKindSpoken.allCases.compactMap(\.kind) == ActivityKind.allCases)
    }

    // MARK: A dose (1.1 to 1.5)

    @Test func aDoseRecordsItsUnitsAndKindAndSaysItsLine() async throws {
        let outcome = await AddInsulinDoseIntent.run(.dose(units: 4, kind: .bolus, time: nil), through: voice())

        let stored = try fixture.events(.insulin)
        #expect(stored.count == 1)
        #expect(try records() == 1)
        #expect(stored.first?.value == 4)
        #expect(stored.first?.kind == "bolus")
        #expect(stored.first?.time == start)
        #expect(line(of: outcome) == "4 units bolus, \(time)")
    }

    @Test func aBasalDoseIsNeverRecordedAsABolus() async throws {
        VoiceSettings.Store(defaults: defaults).write(VoiceSettings(bolusWhenNoKind: true))
        let outcome = await AddInsulinDoseIntent.run(.dose(units: 18, kind: .basal, time: nil), through: voice())

        let stored = try fixture.events(.insulin)
        #expect(stored.map(\.kind) == ["basal"])
        #expect(stored.map(\.value) == [18])
        #expect(line(of: outcome) == "18 units basal, \(time)")
    }

    @Test func aDoseWithNoKindIsABolusWithTheSwitchOn() async throws {
        VoiceSettings.Store(defaults: defaults).write(VoiceSettings(bolusWhenNoKind: true))
        let outcome = await AddInsulinDoseIntent.run(.dose(units: 4, kind: nil, time: nil), through: voice())

        #expect(try fixture.events(.insulin).map(\.kind) == ["bolus"])
        #expect(line(of: outcome) == "4 units bolus, \(time)")
    }

    @Test func aDoseWithNoKindReportsTheKindMissingWithTheSwitchOffAndRecordsNothing() async throws {
        let outcome = await AddInsulinDoseIntent.run(.dose(units: 4, kind: nil, time: nil), through: voice())

        #expect(outcome == .needs(.kind))
        #expect(try records() == 0)
    }

    @Test(arguments: [0, 61, -4])
    func unitsOutsideTheRangeAreReportedMissingAndRecordNothing(_ units: Int) async throws {
        let outcome = await AddInsulinDoseIntent.run(.dose(units: units, kind: .bolus, time: nil), through: voice())

        #expect(outcome == .needs(.units))
        #expect(try records() == 0)
    }

    // MARK: A time (4.3)

    @Test func aSaidTimeIsTheRecordsTime() async throws {
        let outcome = await AddInsulinDoseIntent.run(.dose(units: 4, kind: .bolus, time: "twenty minutes ago"), through: voice())

        #expect(try fixture.events(.insulin).first?.time == start - 20 * 60)
        #expect(line(of: outcome) == "4 units bolus, \(EventText.time(start - 20 * 60))")
    }

    @Test(arguments: ["in ten minutes", "next tuesday"])
    func aTimeThatIsLaterOrNotUnderstoodIsReportedAndNothingIsRecordedAtThePresent(_ words: String) async throws {
        let outcome = await AddInsulinDoseIntent.run(.dose(units: 4, kind: .bolus, time: words), through: voice())

        #expect(outcome == .needs(.time(said: words)))
        #expect(try records() == 0)
    }

    // MARK: Carbohydrate and food (2.1 to 2.5, 9.3)

    @Test func aStatedCarbohydrateRecordsThatFigure() async throws {
        let outcome = await AddCarbohydrateIntent.run(.carbohydrate(grams: 40, name: nil, time: nil), through: voice(lookup: FakeLookup(answer: .match(Self.muffin))))

        let stored = try fixture.events(.intake)
        #expect(stored.map(\.value) == [40], "the lookup's 48 g is not taken in place of the figure said")
        #expect(stored.first?.mark == HandEntry.manual)
        #expect(line(of: outcome) == "40 g carbohydrate, \(time)")
    }

    @Test(arguments: [0, 1000])
    func gramsOutsideTheRangeRecordNothing(_ grams: Int) async throws {
        let outcome = await AddCarbohydrateIntent.run(.carbohydrate(grams: grams, name: "toast", time: nil), through: voice())

        #expect(outcome == .needs(.carbohydrate(food: "toast")))
        #expect(try records() == 0)
    }

    @Test func aFoodReportsTheCarbohydrateMissingWhereTheAppHasNoLookup() async throws {
        let outcome = await RecordFoodIntent.run(.food(phrase: "a muffin", place: nil, time: nil), through: voice())

        #expect(outcome == .needs(.carbohydrate(food: "muffin")))
        #expect(try records() == 0)
    }

    @Test func aFoodIsRecordedWithTheLookupsCarbohydrateProteinAndFat() async throws {
        let outcome = await RecordFoodIntent.run(.food(phrase: "a muffin", place: nil, time: nil), through: voice(lookup: FakeLookup(answer: .match(Self.muffin))))

        let event = try #require(try fixture.events(.intake).first)
        #expect(try records() == 1)
        #expect(event.value == 48)
        #expect(event.protein == 6)
        #expect(event.fat == 20)
        #expect(event.food == "Muffin")
        #expect(event.detail[IntakeKey.spoken] == .string("a muffin"))
        #expect(line(of: outcome) == "Muffin, 100 g (usual serving): 48 g carbohydrate, CoFID 2021")
    }

    @Test func foodsToChooseFromAreReportedAndTheOneChosenIsRecorded() async throws {
        var scone = Self.muffin
        scone.food = "Scone"
        let voice = voice(lookup: FakeLookup(answer: .choice([Self.muffin, scone])))
        let request = SpokenRequest.food(phrase: "a cake", place: nil, time: nil)

        #expect(await RecordFoodIntent.run(request, through: voice) == .needs(.whichFood([Self.muffin, scone])))
        #expect(try records() == 0)

        let outcome = await RecordFoodIntent.run(request, choosing: .food(scone), through: voice)
        #expect(try fixture.events(.intake).first?.food == "Scone")
        #expect(line(of: outcome) == "Scone, 100 g (usual serving): 48 g carbohydrate, CoFID 2021")
    }

    @Test func aFoodOfNoCarbohydrateWhoseSourceGivesNothingElseIsSaidAndNotRecorded() async throws {
        let source = FoodSource(kind: .table, name: "CoFID 2021")
        let water = FoodMatch(food: "Water", figure: .per100Grams(0), source: source, amount: MatchedAmount(grams: 250, isStated: false, source: source))
        let outcome = await RecordFoodIntent.run(.food(phrase: "water", place: nil, time: nil), through: voice(lookup: FakeLookup(answer: .match(water))))

        #expect(outcome == .failed("Water, 250 g (usual serving): 0 g carbohydrate, CoFID 2021. Nothing was recorded."))
        #expect(try records() == 0)
    }

    @Test func aQuickAddsNameRecordsItsValues() async throws {
        let pint = FoodMatch(food: "A pint", figure: .perServing(17), source: FoodSource(kind: .quickAdd, name: "Quick add"), amount: MatchedAmount(grams: nil, isStated: false, source: nil))
        let outcome = await RecordFoodIntent.run(.food(phrase: "a pint", place: nil, time: nil), through: voice(lookup: FakeLookup(answer: .match(pint))))

        let event = try #require(try fixture.events(.intake).first)
        #expect(event.value == 17)
        #expect(event.alcohol == 2.2)
        #expect(event.mark == HandEntry.quickAdd)
        #expect(line(of: outcome) == "A pint: 17 g carbohydrate, quick add")
    }

    // MARK: A reading and an activity (4.1, 4.2)

    @Test func aGlucoseReadingRecordsItsValue() async throws {
        let outcome = await RecordGlucoseIntent.run(.glucose(value: 6.4, time: nil), through: voice())

        let stored = try fixture.readings()
        #expect(stored.map(\.value) == [6.4])
        #expect(try records() == 1)
        #expect(line(of: outcome) == "6.4 mmol/L, \(time)")
    }

    @Test(arguments: [0.5, 30.1, 64])
    func aReadingOutsideTheRangeRecordsNothing(_ value: Double) async throws {
        #expect(await RecordGlucoseIntent.run(.glucose(value: value, time: nil), through: voice()) == .needs(.glucose))
        #expect(try records() == 0)
    }

    @Test func anActivityRecordsItsKindAndMinutes() async throws {
        let outcome = await RecordActivityIntent.run(.activity(kind: .walk, minutes: 30, time: nil), through: voice())

        let event = try #require(try fixture.events(.activity).first)
        #expect(event.kind == "walk")
        #expect(event.value == 30)
        #expect(line(of: outcome) == "Walk, 30 min, \(time)")
    }

    // MARK: A write that throws (1.3)

    @Test func aWriteThatThrowsSaysNothingWasRecorded() async throws {
        let voice = voice()
        try fixture.breakWrites()

        #expect(await AddInsulinDoseIntent.run(.dose(units: 4, kind: .bolus, time: nil), through: voice) == .failed("Nothing was recorded."))
        #expect(await RecordGlucoseIntent.run(.glucose(value: 6.4, time: nil), through: voice) == .failed("Nothing was recorded."))
    }

    /// Only a food that may not be recorded is said with its line (Q27); a write that throws gives no line.
    @Test func aFoodWhoseWriteThrowsSaysNothingWasRecordedWithoutItsLine() async throws {
        let voice = voice(lookup: FakeLookup(answer: .match(Self.muffin)))
        try fixture.breakWrites()

        #expect(await RecordFoodIntent.run(.food(phrase: "a muffin", place: nil, time: nil), through: voice) == .failed("Nothing was recorded."))
    }

    // MARK: An amount answered (2.2)

    @Test func anAnswerThatIsAnAmountAloneIsPutWithTheFoodMatched() {
        #expect(RecordFoodIntent.amountAlone("150 grams", of: "Muffin") == .grams(150))
        #expect(RecordFoodIntent.amountAlone("150 grams", of: "Rice, white, boiled") == .grams(150))
        #expect(RecordFoodIntent.amountAlone("two slices", of: "Seven-grain bread") == .count(2, of: "slice"))
        #expect(RecordFoodIntent.amountAlone("porridge", of: "Muffin") == nil)
        #expect(RecordFoodIntent.amountAlone("40 grams of carbs", of: "Muffin") == nil)
    }

    @Test func aDatabaseThatCannotBeOpenedSaysNothingWasRecorded() async {
        let locked = VoiceServices(router: AppRouter(), prefill: EntryPrefill()) { nil }

        #expect(await AddInsulinDoseIntent.run(.dose(units: 4, kind: .bolus, time: nil), through: locked) == .failed("Nothing was recorded."))
        #expect(await UndoLastRecordIntent.run(through: locked) == "Nothing was removed.")
    }

    // MARK: Undo (5.2)

    @Test func undoRemovesTheLastRecordAndSaysItsLineThenSaysThereIsNothing() async throws {
        let voice = voice()
        _ = await AddInsulinDoseIntent.run(.dose(units: 4, kind: .bolus, time: nil), through: voice)

        #expect(await UndoLastRecordIntent.run(through: voice) == "Removed: 4 units bolus, \(time)")
        #expect(try records() == 0)
        #expect(await UndoLastRecordIntent.run(through: voice) == "Nothing to undo.")
    }

    // MARK: A quick add from the last record (9.2)

    @Test func saveQuickAddSavesTheLastIntakeUnderItsNameAndSaysSo() async throws {
        let voice = voice()
        _ = await AddCarbohydrateIntent.run(.carbohydrate(grams: 48, name: "Muffin", time: nil), through: voice)

        #expect(await SaveQuickAddIntent.run(name: nil, through: voice) == .said("Saved: Muffin, 48 g carbohydrate"))
        #expect(fixture.presets.all().contains { $0.name == "Muffin" && $0.carbs == 48 })
    }

    @Test func saveQuickAddReportsTheNameMissingAndSavesUnderTheOneGiven() async throws {
        let voice = voice()
        let before = fixture.presets.all()
        _ = await AddCarbohydrateIntent.run(.carbohydrate(grams: 48, name: nil, time: nil), through: voice)

        #expect(await SaveQuickAddIntent.run(name: nil, through: voice) == .needsName)
        #expect(await SaveQuickAddIntent.run(name: "  ", through: voice) == .needsName)
        #expect(await SaveQuickAddIntent.run(name: String(repeating: "m", count: 41), through: voice) == .needsName)
        #expect(fixture.presets.all() == before)
        #expect(await SaveQuickAddIntent.run(name: "Porridge", through: voice) == .said("Saved: Porridge, 48 g carbohydrate"))
    }

    @Test func saveQuickAddSaysWhereThereIsNothingToSave() async {
        #expect(await SaveQuickAddIntent.run(name: "Porridge", through: voice()) == .said("There is no meal or intake to save."))
    }

    // MARK: What is kept of a request

    @Test func theValuesReceivedAreNamedAsTheDescriptionNamesThem() {
        #expect(SpokenRequest.dose(units: 4, kind: nil, time: nil).received == ["units": .number(4)])
        #expect(SpokenRequest.dose(units: 4, kind: .basal, time: "at 2 pm").received == ["units": .number(4), "kind": .string("basal"), "time": .string("at 2 pm")])
        #expect(SpokenRequest.food(phrase: "a muffin", place: "the bakery", time: nil).received == ["food": .string("a muffin"), "place": .string("the bakery")])
        #expect(SpokenRequest.glucose(value: 6.4, time: nil).received == ["value": .number(6.4)])
        #expect(SpokenRequest.activity(kind: .waterPolo, minutes: 90, time: nil).received == ["kind": .string("water polo"), "minutes": .number(90)])
    }
}
