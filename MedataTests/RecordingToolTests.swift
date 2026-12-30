import AppIntents
import FoodLookup
import Foundation
@testable import Medata
import Records
import Testing
import Training
import Voice

/// The tools Siri records with, held to `Requests.json` (voice 10.4, 1.1), and what each writes and says
/// (sections 1, 2 and 4; 5.2, 9.2). It is 08:00 UTC on 2027-01-15.
@MainActor
struct RecordingToolTests {
    /// The tool of each request, by its name in the file.
    static let tools: [String: any AppIntent.Type] = [
        "dose": AddInsulinDoseIntent.self, "food": RecordFoodIntent.self, "carbohydrate": AddCarbohydrateIntent.self,
        "glucose": RecordGlucoseIntent.self, "activity": RecordActivityIntent.self, "undo": UndoLastRecordIntent.self,
        "save quick add": SaveQuickAddIntent.self,
    ]
    private static let launchers = ["capture": "CaptureIntent", "log dose": "LogDoseIntent", "speak": "SpeakIntent"]

    // MARK: The description

    @Test func eachRequestHasItsToolAndEachToolItsRequest() throws {
        let extracted = try ExtractedIntents()
        let named = Self.tools.mapValues { "\($0)" }.merging(Self.launchers) { tool, _ in tool }
        #expect(Set(named.keys) == Set(RequestCatalogue.bundled.requests.map(\.request)))
        #expect(Set(extracted.actions.filter(\.value.isTool).keys) == Set(named.values))
        for described in RequestCatalogue.bundled.requests {
            let tool = try #require(named[described.request])
            let action = try #require(extracted.actions[tool], "\(tool)")
            #expect(action.title == described.title)
            #expect(action.description == described.description)
            #expect(action.parameters.map(\.name) == described.values.map(\.name))
            for (parameter, value) in zip(action.parameters, described.values) {
                let context: Comment = "\(described.request): \(value.name)"
                #expect(parameter.title.lowercased() == value.name, context)
                #expect(parameter.description == value.description, context)
                #expect(parameter.range == value.range, context)
                #expect(try extracted.words(of: parameter) == Self.words(value), context)
            }
        }
    }

    /// What Siri has to leave empty can be left empty; what it cannot is asked for before the tool runs.
    @Test func onlyWhatAToolAsksForItselfIsOptional() throws {
        let extracted = try ExtractedIntents()
        for described in RequestCatalogue.bundled.requests.filter({ Self.tools[$0.request] != nil }) {
            let tool = try #require(Self.tools[described.request])
            let action = try #require(extracted.actions["\(tool)"])
            for (parameter, value) in zip(action.parameters, described.values) {
                // The switch may give a dose its kind (1.5), so the system must not ask for it first.
                let expected = !value.required || (described.request == "dose" && value.name == "kind")
                #expect(parameter.isOptional == expected, "\(described.request): \(value.name)")
            }
        }
    }

    @Test func eachRecordingToolRunsWithNothingOpenedAndReadsAsASentence() throws {
        let extracted = try ExtractedIntents()
        for tool in Self.tools.values {
            #expect(tool.supportedModes == .background, "\(tool)")
            #expect(try #require(extracted.actions["\(tool)"]).hasSummary, "\(tool)")
        }
    }

    /// Nothing but the lookup can give a food its figure (Q13).
    @Test func theFoodToolHasNoValueForAFigure() throws {
        let food = try #require(try ExtractedIntents().actions["RecordFoodIntent"])
        #expect(food.parameters.map(\.name) == ["food", "place", "time"])
    }

    /// The questions are read from the file as a tool is made, which ends the app where one is not there.
    @Test func everyQuestionIsTheFiles() {
        for tool in Self.tools.values { _ = tool.init() }
        _ = SaveRecordAsQuickAddIntent()
    }

    @Test func everyKindIsOneThatIsStored() {
        #expect(InsulinKindSpoken.allCases.map(\.rawValue) == InsulinKind.allCases.map(\.rawValue))
        #expect(Set(ActivityKindSpoken.allCases.map(\.rawValue)) == Set(ActivityKind.allCases.map(\.rawValue)))
    }

    /// The words that say each option, those it is misheard as included.
    private static func words(_ value: RequestCatalogue.Value) -> [String: Set<String>] {
        (value.options ?? [:]).reduce(into: [:]) { words, option in
            words[option.key] = Set(option.value + (value.heardAs?[option.key] ?? []) + [option.key])
        }
    }

    // MARK: The values a tool hands on

    @Test func eachToolsValuesAreItsRequest() {
        let dose = AddInsulinDoseIntent()
        (dose.units, dose.kind, dose.time) = (4, .basal, "an hour ago")
        #expect(dose.request == .dose(units: 4, kind: .basal, time: "an hour ago"))
        dose.kind = .bolus
        #expect(dose.request == .dose(units: 4, kind: .bolus, time: "an hour ago"))
        (dose.kind, dose.time) = (nil, nil)
        #expect(dose.request == .dose(units: 4, kind: nil, time: nil))

        let food = RecordFoodIntent()
        (food.food, food.place) = ("two muffins", "the canteen")
        #expect(food.request == .food(phrase: "two muffins", place: "the canteen", time: nil))

        let carbohydrate = AddCarbohydrateIntent(name: "zzzz", time: "at 2 pm")
        carbohydrate.grams = 40
        #expect(carbohydrate.request == .carbohydrate(grams: 40, name: "zzzz", time: "at 2 pm"))

        let glucose = RecordGlucoseIntent()
        glucose.value = 6.4
        #expect(glucose.request == .glucose(value: 6.4, time: nil))

        let activity = RecordActivityIntent()
        for kind in ActivityKindSpoken.allCases {
            (activity.kind, activity.minutes) = (kind, 30)
            #expect(activity.request == .activity(kind: ActivityKind(rawValue: kind.rawValue), minutes: 30, time: nil))
        }
    }

    // MARK: What a tool writes and says

    private let fixture: EntryFixture
    private var now: String { EventText.time(EntryFixture.start) }

    init() throws {
        fixture = try EntryFixture()
        fixture.schedules.all().map(\.id).forEach(fixture.schedules.delete)
    }

    private func line(_ outcome: ToolOutcome) -> String? {
        if case .recorded(let recorded) = outcome { recorded.line } else { nil }
    }

    private func muffin(_ grams: Double?, source: String = "CoFID 2021") -> FoodMatch {
        let table = FoodSource(kind: .table, name: source)
        return FoodMatch(
            food: "Muffin", figure: .per100Grams(48), protein: .per100Grams(6), fat: .per100Grams(13), source: table,
            amount: grams.map { MatchedAmount(grams: $0, isStated: false, source: table) }
        )
    }

    @Test(arguments: InsulinKind.allCases) func aDoseIsRecordedAsSaid(kind: InsulinKind) async throws {
        let voice = fixture.voice()
        #expect(line(await AddInsulinDoseIntent.run(.dose(units: 4, kind: kind, time: nil), through: voice)) == "4 units \(kind.rawValue), \(now)")
        let doses = try fixture.events(.insulin)
        #expect(doses.map(\.value) == [4] && doses.map(\.kind) == [kind.rawValue] && doses.map(\.time) == [EntryFixture.start])
    }

    @Test func aStatedCarbohydrateAReadingAndAnActivityAreRecordedAsSaid() async throws {
        let voice = fixture.voice()
        #expect(line(await AddCarbohydrateIntent.run(.carbohydrate(grams: 40, name: "Toast", time: nil), through: voice)) == "40 g carbohydrate, \(now)")
        #expect(line(await RecordGlucoseIntent.run(.glucose(value: 6.4, time: nil), through: voice)) == "6.4 mmol/L, \(now)")
        #expect(line(await RecordActivityIntent.run(.activity(kind: .walk, minutes: 30, time: nil), through: voice)) == "Walk, 30 min, \(now)")
        #expect(try fixture.events(.intake).map(\.value) == [40] && fixture.events(.intake).map(\.food) == ["Toast"])
        #expect(try fixture.readings().map(\.value) == [6.4])
        #expect(try fixture.events(.activity).map(\.value) == [30])
    }

    @Test func aDoseWithNoKindFollowsTheSwitch() async throws {
        let voice = fixture.voice()
        #expect(await AddInsulinDoseIntent.run(.dose(units: 4, kind: nil, time: nil), through: voice) == .needs(.kind))
        #expect(try fixture.events(.insulin).isEmpty)

        fixture.voiceSettings.write(VoiceSettings(bolusWhenNoKind: true))
        #expect(line(await AddInsulinDoseIntent.run(.dose(units: 4, kind: nil, time: nil), through: voice)) == "4 units bolus, \(now)")
        #expect(line(await AddInsulinDoseIntent.run(.dose(units: 5, kind: .basal, time: nil), through: voice)) == "5 units basal, \(now)")
        #expect(try fixture.events(.insulin).map(\.kind) == ["bolus", "basal"])
    }

    @Test(arguments: [nil, 0, 61, -4]) func unitsNoDoseMayHaveAreAskedFor(units: Int?) async throws {
        #expect(await AddInsulinDoseIntent.run(.dose(units: units, kind: .bolus, time: nil), through: fixture.voice()) == .needs(.units))
        #expect(try fixture.events(.insulin).isEmpty)
    }

    @Test func aSaidTimeIsTheRecordsAndOneNotUnderstoodIsAskedFor() async throws {
        let voice = fixture.voice()
        let earlier = EntryFixture.start - 20 * 60
        let recorded = await AddInsulinDoseIntent.run(.dose(units: 4, kind: .bolus, time: "twenty minutes ago"), through: voice)
        #expect(line(recorded) == "4 units bolus, \(EventText.time(earlier))")
        #expect(try fixture.events(.insulin).map(\.time) == [earlier])
        for said in ["yesterday", "in ten minutes"] {
            #expect(await RecordGlucoseIntent.run(.glucose(value: 6, time: said), through: voice) == .needs(.time(said: said)))
        }
        #expect(try fixture.readings().isEmpty)
    }

    @Test func aFoodTheAppCannotLookUpNeedsItsCarbohydrate() async throws {
        let asked = await RecordFoodIntent.run(.food(phrase: "a muffin", place: nil, time: nil), through: fixture.voice())
        #expect(asked == .needs(.carbohydrate(food: "muffin")))
        #expect(try fixture.events(.intake).isEmpty)
    }

    @Test func aFoodIsRecordedWithTheLookupsFigures() async throws {
        let voice = fixture.voice(lookup: FixedLookup(answer: .match(muffin(100))))
        let recorded = await RecordFoodIntent.run(.food(phrase: "a muffin", place: nil, time: nil), through: voice)
        #expect(line(recorded) == "Muffin, 100 g (usual serving): 48 g carbohydrate, CoFID 2021")
        let intake = try #require(try fixture.events(.intake).first)
        #expect(intake.value == 48 && intake.protein == 6 && intake.fat == 13)
        #expect(intake.detail["spoken"] == .string("a muffin"))
    }

    @Test func severalFoodsAreAskedAboutAndTheOneChosenIsRecorded() async throws {
        let matches = [muffin(100), muffin(60)]
        let voice = fixture.voice(lookup: FixedLookup(answer: .choice(matches)))
        let request = SpokenRequest.food(phrase: "a muffin", place: nil, time: nil)
        #expect(await RecordFoodIntent.run(request, through: voice) == .needs(.whichFood(matches)))
        #expect(try fixture.events(.intake).isEmpty)
        _ = await RecordFoodIntent.run(request, choosing: .food(matches[1]), through: voice)
        #expect(try fixture.events(.intake).map(\.value) == [29])
    }

    @Test func aFoodWithNoAmountTakesTheWeightGiven() async throws {
        let milk = muffin(nil)
        let voice = fixture.voice(lookup: FixedLookup(answer: .match(milk)))
        let request = SpokenRequest.food(phrase: "a glass of milk", place: nil, time: nil)
        #expect(await RecordFoodIntent.run(request, through: voice) == .needs(.amount(of: milk)))
        let amount = try #require(RecordFoodIntent.amount(in: "200 grams"))
        _ = await RecordFoodIntent.run(request, choosing: .amount(amount, of: milk), through: voice)
        #expect(try fixture.events(.intake).map(\.value) == [96])
        #expect(try fixture.events(.intake).map { $0.detail["spoken"] } == [.string("a glass of milk")])
    }

    /// `150` said for a figure by the serving is 150 servings, so such a food is asked for by the serving.
    @Test func theQuestionForAnAmountIsForWhatTheFigureTakes() {
        #expect(RecordFoodIntent.amountQuestion(for: muffin(nil)) == "How much Muffin? Say its weight, such as 150 grams.")
        let bar = FoodMatch(food: "Bar", figure: .perServing(20), source: FoodSource(kind: .table, name: "CoFID 2021"), amount: nil)
        #expect(RecordFoodIntent.amountQuestion(for: bar) == "How many servings of Bar?")
        #expect(RecordFoodIntent.amount(in: "two") == .count(2, of: nil))
        #expect(RecordFoodIntent.amount(in: "200 grams of rice") == nil, "a food said again is looked up again")
        #expect(RecordFoodIntent.amount(in: "a lot") == nil)
    }

    /// Q27: the food's own line, so that the user knows what was looked up.
    @Test func aFoodOfNothingIsSaidAndNotRecorded() async throws {
        let table = FoodSource(kind: .table, name: "CoFID 2021")
        let water = FoodMatch(food: "Water", figure: .per100Grams(0), source: table, amount: MatchedAmount(grams: 200, isStated: true, source: nil))
        let voice = fixture.voice(lookup: FixedLookup(answer: .match(water)))
        let outcome = await RecordFoodIntent.run(.food(phrase: "200 g of water", place: nil, time: nil), through: voice)
        #expect(outcome == .failed("Water, 200 g: 0 g carbohydrate, CoFID 2021. Nothing was recorded."))
        #expect(try fixture.events(.intake).isEmpty)
    }

    private func pint() -> FoodMatch {
        let source = FoodSource(kind: .quickAdd, name: "Quick add")
        return FoodMatch(food: "A pint", figure: .perServing(17), source: source, amount: MatchedAmount(grams: nil, isStated: false, source: source))
    }

    @Test func aQuickAddsNameRecordsItsValues() async throws {
        let voice = fixture.voice(lookup: FixedLookup(answer: .match(pint())))
        let recorded = await RecordFoodIntent.run(.food(phrase: "a pint", place: nil, time: nil), through: voice)
        #expect(line(recorded) == "A pint: 17 g carbohydrate, quick add")
        let intake = try #require(try fixture.events(.intake).first)
        #expect(intake.value == 17 && intake.alcohol == 2.2 && intake.mark == "quick add")
    }

    @Test func twoQuickAddsOfOneNameAreAskedAbout() async throws {
        try fixture.presets.save(Preset(name: "A pint", carbs: 12))
        let voice = fixture.voice(lookup: FixedLookup(answer: .match(pint())))
        let request = SpokenRequest.food(phrase: "a pint", place: nil, time: nil)
        guard case .needs(.whichQuickAdd(let named)) = await RecordFoodIntent.run(request, through: voice) else {
            Issue.record("not asked which")
            return
        }
        _ = await RecordFoodIntent.run(request, choosing: .quickAdd(try #require(named.first { $0.carbs == 12 })), through: voice)
        #expect(try fixture.events(.intake).map(\.value) == [12])
    }

    // MARK: A write that fails (1.3)

    @Test func aWriteThatThrowsSaysThatNothingWasRecorded() async throws {
        let voice = fixture.voice()
        try fixture.breakWrites()
        #expect(await AddInsulinDoseIntent.run(.dose(units: 4, kind: .bolus, time: nil), through: voice) == .failed("Nothing was recorded."))
        #expect(await RecordGlucoseIntent.run(.glucose(value: 6.4, time: nil), through: voice) == .failed("Nothing was recorded."))
        #expect(await UndoLastRecordIntent.run(through: voice) == "Nothing to undo.")
        #expect(await SaveQuickAddIntent.run(nil, through: voice) == .said("Nothing was saved."))
    }

    @Test func aDatabaseThatCannotBeOpenedSaysTheSame() async {
        let voice = VoiceServices { nil }
        #expect(await AddInsulinDoseIntent.run(.dose(units: 4, kind: .bolus, time: nil), through: voice) == .failed("Nothing was recorded."))
        #expect(await UndoLastRecordIntent.run(through: voice) == "Nothing was removed.")
    }

    // MARK: Undo and quick adds

    @Test func undoSaysWhatItRemoved() async throws {
        let voice = fixture.voice()
        _ = await AddInsulinDoseIntent.run(.dose(units: 4, kind: .bolus, time: nil), through: voice)
        #expect(await UndoLastRecordIntent.run(through: voice) == "Removed: 4 units bolus, \(now)")
        #expect(try fixture.events(.insulin).isEmpty)
        #expect(await UndoLastRecordIntent.run(through: voice) == "Nothing to undo.")
    }

    @Test func theLastIntakeIsSavedAsAQuickAdd() async throws {
        let voice = fixture.voice()
        #expect(await SaveQuickAddIntent.run(nil, through: voice) == .said("There is no meal or carbohydrate to save."))
        _ = await AddCarbohydrateIntent.run(.carbohydrate(grams: 40, name: nil, time: nil), through: voice)
        #expect(await SaveQuickAddIntent.run(nil, through: voice) == .needsName)
        #expect(await SaveQuickAddIntent.run("Toast", through: voice) == .said("Saved: Toast, 40 g carbohydrate"))
        fixture.clock.now += 60
        _ = await RecordFoodIntent.run(
            .food(phrase: "a muffin", place: nil, time: nil), through: fixture.voice(lookup: FixedLookup(answer: .match(muffin(100))))
        )
        #expect(await SaveQuickAddIntent.run(nil, through: voice) == .said("Saved: Muffin, 48 g carbohydrate"))
    }

    // MARK: What developer mode keeps, and choices

    @Test func aRequestIsKeptAsItArrivedAndNotAsItWasAnswered() async throws {
        fixture.developerMode.isOn = true
        let heard = Heard(.dose(units: 4, kind: nil, time: nil))
        #expect(heard == Heard(route: .siri, received: ["units": .number(4)]))
        _ = await AddInsulinDoseIntent.run(.dose(units: 4, kind: .basal, time: nil), heard: heard, through: fixture.voice())
        #expect(try fixture.keptRequests().map(\.received) == [["units": .number(4)]])
        #expect(try fixture.keptRequests().first?.recorded?.kind == "basal")
        #expect(Heard(.activity(kind: .waterPolo, minutes: 60, time: "at 2 pm")).received == [
            "kind": .string("water polo"), "minutes": .number(60), "time": .string("at 2 pm"),
        ])
    }

    @Test func aChoiceIsKnownByItsTitle() {
        let titles = ["Plain scone, 60 g: 30 g", "Fruit scone, 100 g: 55 g", "100% juice, 100 g: 10 g"]
        for (index, title) in titles.enumerated() {
            #expect(ToolChoice.index(of: ToolChoice.option(title), in: titles) == index)
        }
        #expect(ToolChoice.index(of: ToolChoice.option("Scone"), in: titles) == nil)
    }
}

/// The intents as the system reads them: the app's `Metadata.appintents`, which the build writes.
struct ExtractedIntents {
    struct Parameter {
        let name, title: String
        let description: String?
        let isOptional: Bool
        let range: [Double]?
        /// The identifier of its `AppEnum`.
        let kind: String?
    }

    struct Action {
        let title: String
        let description: String?
        let isTool, isDiscoverable, hasSummary: Bool
        let parameters: [Parameter]
    }

    let actions: [String: Action]
    /// The words of each case of each `AppEnum`: its identifier, title and synonyms.
    private let kinds: [String: [String: Set<String>]]

    init() throws {
        let url = Bundle.main.bundleURL.appending(path: "Metadata.appintents/extract.actionsdata")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        actions = try #require(root["actions"] as? [String: [String: Any]]).mapValues(Self.action)
        kinds = Dictionary(uniqueKeysWithValues: try #require(root["enums"] as? [[String: Any]]).map { kind in
            let cases = (kind["cases"] as? [[String: Any]] ?? []).map { option in
                let shown = option["displayRepresentation"] as? [String: Any]
                let synonyms = (shown?["synonyms"] as? [[String: Any]] ?? []).compactMap { $0["key"] as? String }
                let identifier = option["identifier"] as? String ?? ""
                return (identifier, Set(synonyms + [identifier, Self.key(shown?["title"])?.lowercased() ?? ""]))
            }
            return (kind["identifier"] as? String ?? "", Dictionary(uniqueKeysWithValues: cases))
        })
    }

    /// The words of each option of a value; empty for a value that is no choice.
    func words(of parameter: Parameter) throws -> [String: Set<String>] {
        guard let kind = parameter.kind else { return [:] }
        return try #require(kinds[kind])
    }

    private static func key(_ text: Any?) -> String? { (text as? [String: Any])?["key"] as? String }

    private static func action(_ json: [String: Any]) -> Action {
        Action(
            title: key(json["title"]) ?? "",
            description: key((json["descriptionMetadata"] as? [String: Any])?["descriptionText"]),
            isTool: (json["systemProtocols"] as? [String] ?? []).contains("com.apple.link.systemProtocol.ToolIntent"),
            isDiscoverable: json["isDiscoverable"] as? Bool ?? true,
            hasSummary: (json["actionConfiguration"] as? [String: Any])?["actionSummary"] != nil,
            parameters: (json["parameters"] as? [[String: Any]] ?? []).map(parameter)
        )
    }

    private static func parameter(_ json: [String: Any]) -> Parameter {
        // A list of names each followed by its value.
        let metadata = json["typeSpecificMetadata"] as? [Any] ?? []
        func bound(_ name: String) -> Double? {
            guard let index = metadata.firstIndex(where: { $0 as? String == "LNValueTypeMetadataKeyNumber\(name)Bound" }) else { return nil }
            return ((metadata[index + 1] as? [String: Any])?["double"] as? [String: Any])?["wrapper"] as? Double
        }
        let range = [bound("Lower"), bound("Upper")].compactMap(\.self)
        let kind = ((json["valueType"] as? [String: Any])?["linkEnumeration"] as? [String: Any])?["wrapper"] as? [String: Any]
        return Parameter(
            name: json["name"] as? String ?? "", title: key(json["title"]) ?? "", description: key(json["parameterDescription"]),
            isOptional: json["isOptional"] as? Bool ?? false, range: range.isEmpty ? nil : range, kind: kind?["identifier"] as? String
        )
    }
}
