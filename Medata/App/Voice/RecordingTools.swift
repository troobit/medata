import AppIntents
import FoodLookup
import Foundation
import Records
import Voice

// The seven tools Siri and the Shortcuts app record through (voice design, What the tools are). Each is a set of
// values and nothing else: its values become a `SpokenRequest`, `VoiceResolver` says what is missing, and
// `VoiceServices` writes the record with the entry sheet's writers. Titles, descriptions, ranges and synonyms
// are those of `Voice/Requests.json`, and `RecordingToolTests` compares them; the questions are read from it.
//
// A tool's work is its static `run`, which the tests call: a dependency can be read only while the system runs the tool.

/// What a tool's run came to.
nonisolated enum ToolOutcome: Equatable, Sendable {
    /// The record was written; its line is what is said.
    case recorded(Recorded)
    /// The one value still wanted; nothing was written.
    case needs(Missing)
    /// Nothing was written, and this is said.
    case failed(String)

    static let nothingRecorded = "Nothing was recorded."
}

/// What a tool did with the one value it lacked.
nonisolated enum ToolAnswer: Sendable {
    /// The user's answer is in the tool's values.
    case put
    case chose(VoiceResolver.Choice)
    /// The tool has no question for it.
    case cannot
}

/// A tool that records one request.
nonisolated protocol RecordingTool {
    /// The values as they arrived.
    var request: SpokenRequest { get }
    /// Asks for the one value missing and puts the answer among the tool's values. Throws where the user gives none.
    func answer(_ missing: Missing) async throws -> ToolAnswer
}

@MainActor
extension RecordingTool where Self: AppIntent {
    /// Resolves the request and, where it is complete, writes it. A write that throws has written nothing.
    static func run(_ request: SpokenRequest, choosing choice: VoiceResolver.Choice? = nil, through voice: VoiceServices) async -> ToolOutcome {
        guard let resolver = try? voice.resolver() else { return .failed(ToolOutcome.nothingRecorded) }
        switch await resolver.resolve(request, choosing: choice) {
        case .needs(let missing):
            return .needs(missing)
        case .complete(let understood):
            do {
                return .recorded(try await voice.record(understood, heard: Heard(route: .siri, received: request.received)))
            } catch EntryError.outOfRange {
                // A food of 0 g whose source gives no protein or fat is said, and not recorded (Q27).
                if case .intake(let intake) = understood, let match = intake.match {
                    return .failed("\(MealText.spoken(match, carbohydrate: intake.carbs)). \(ToolOutcome.nothingRecorded)")
                }
                return .failed(ToolOutcome.nothingRecorded)
            } catch {
                return .failed(ToolOutcome.nothingRecorded)
            }
        }
    }

    /// The loop every recording tool performs: resolve, ask for the one value missing, and resolve again, until the
    /// record is written or nothing can be. A question the user abandons throws, and the request is kept as abandoned,
    /// as is one that ends at a value the tool has no question for.
    func recorded(through voice: VoiceServices) async throws -> ToolOutcome {
        var choice: VoiceResolver.Choice?
        while true {
            let asked = request
            let outcome = await Self.run(asked, choosing: choice, through: voice)
            switch outcome {
            case .recorded(let recorded):
                await askSchedule(recorded, through: voice)
                return outcome
            case .failed:
                return outcome
            case .needs(let missing):
                do {
                    switch try await answer(missing) {
                    case .put: choice = nil
                    case .chose(let chosen): choice = chosen
                    case .cannot:
                        voice.abandoned(asked, heard: Heard(route: .siri, received: asked.received), at: missing)
                        return outcome
                    }
                } catch {
                    voice.abandoned(asked, heard: Heard(route: .siri, received: asked.received), at: missing)
                    throw error
                }
            }
        }
    }

    /// Asks whether a dose taken early was the scheduled one, as the app's own alert does (dosing 11.10). No answer changes nothing.
    private func askSchedule(_ recorded: Recorded, through voice: VoiceServices) async {
        guard let question = recorded.question else { return }
        let yes = IntentChoiceOption(title: "Yes")
        let answer = try? await requestChoice(between: [yes, IntentChoiceOption(title: "No")], dialog: Self.dialog("\(recorded.line). \(question.text)"))
        if answer == yes {
            voice.confirm(question)
        }
    }

}

nonisolated extension RecordingTool where Self: AppIntent {
    /// Asks which of `options`, each under its title, and gives the one chosen.
    func choose<Option>(among options: [Option], title: (Option) -> String, dialog: String = "Which one?") async throws -> Option? {
        let choices = options.map(title).map { IntentChoiceOption(title: LocalizedStringResource(stringLiteral: $0)) }
        let chosen = try await requestChoice(between: choices, dialog: Self.dialog(dialog))
        return choices.firstIndex(of: chosen).map { options[$0] }
    }

    /// Words made at run time, said as they are.
    static func dialog(_ text: String) -> IntentDialog {
        IntentDialog(LocalizedStringResource(stringLiteral: text))
    }

    /// What is said and shown of an outcome that asks nothing more: the record's line and its card, or what failed and no card.
    static func result(of outcome: ToolOutcome) -> IntentResultContainer<Never, Never, _SnippetIntentContainer, IntentDialog> {
        switch outcome {
        case .recorded(let recorded): .result(dialog: dialog(recorded.line), snippetIntent: RecordCardIntent(recorded))
        case .failed(let text): .result(dialog: dialog(text), snippetIntent: EmptySnippetIntent())
        case .needs: .result(dialog: dialog(ToolOutcome.nothingRecorded), snippetIntent: EmptySnippetIntent())
        }
    }
}

extension SpokenRequest {
    /// The values as a kept request holds them, under their names in the description.
    nonisolated var received: [String: Detail.Value] {
        var values: [String: Detail.Value] = [:]
        func put(_ name: String, _ text: String?) { values[name] = text.map(Detail.Value.string) }
        func put(_ name: String, _ number: Double?) { values[name] = number.map(Detail.Value.number) }
        switch self {
        case .dose(let units, let kind, let time):
            put("units", units.map(Double.init))
            put("kind", kind?.rawValue)
            put("time", time)
        case .food(let phrase, let place, let time):
            put("food", phrase)
            put("place", place)
            put("time", time)
        case .carbohydrate(let grams, let name, let time):
            put("grams", grams.map(Double.init))
            put("name", name)
            put("time", time)
        case .glucose(let value, let time):
            put("value", value)
            put("time", time)
        case .activity(let kind, let minutes, let time):
            put("kind", kind?.rawValue)
            put("minutes", minutes.map(Double.init))
            put("time", time)
        }
        return values
    }
}

/// The question asked for a value, as `Requests.json` words it, so no tool words one of its own.
nonisolated enum Ask {
    static func question(_ request: String, _ value: String) -> String {
        RequestCatalogue.bundled.described(request)?.values.first { $0.name == value }?.ask ?? ""
    }

    static func dialog(_ request: String, _ value: String) -> IntentDialog {
        IntentDialog(LocalizedStringResource(stringLiteral: question(request, value)))
    }
}

// MARK: - Kinds

/// Bolus or basal, with the words that mean each and the words the phone has heard in their place.
nonisolated enum InsulinKindSpoken: String, AppEnum {
    case bolus, basal

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Insulin kind"
    static let caseDisplayRepresentations: [InsulinKindSpoken: DisplayRepresentation] = [
        .bolus: DisplayRepresentation(title: "Bolus", synonyms: ["mealtime insulin", "rapid insulin", "correction", "bose", "bolas"]),
        .basal: DisplayRepresentation(title: "Basal", synonyms: ["background insulin", "long-acting insulin"]),
    ]

    var kind: InsulinKind? { InsulinKind(rawValue: rawValue) }
}

/// The seven kinds of activity (records 7.1).
nonisolated enum ActivityKindSpoken: String, AppEnum {
    case swim, waterPolo = "water polo", cycle, run, walk, gym, other

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Activity"
    static let caseDisplayRepresentations: [ActivityKindSpoken: DisplayRepresentation] = [
        .swim: DisplayRepresentation(title: "Swim", synonyms: ["swimming", "swam"]),
        .waterPolo: DisplayRepresentation(title: "Water polo", synonyms: ["polo"]),
        .cycle: DisplayRepresentation(title: "Cycle", synonyms: ["cycling", "cycled", "bike ride"]),
        .run: DisplayRepresentation(title: "Run", synonyms: ["running", "ran", "jog"]),
        .walk: DisplayRepresentation(title: "Walk", synonyms: ["walking", "walked"]),
        .gym: DisplayRepresentation(title: "Gym", synonyms: ["weights", "workout"]),
        .other: DisplayRepresentation(title: "Other", synonyms: ["exercise"]),
    ]

    var kind: ActivityKind? { ActivityKind(rawValue: rawValue) }
}

// MARK: - The tools

@AppIntent(.tool)
struct AddInsulinDoseIntent: AppIntent, RecordingTool {
    static let title: LocalizedStringResource = "Add insulin dose"
    static let description: IntentDescription? = IntentDescription(
        "Records an insulin dose the person has taken. The number of units and the kind are only ever the ones the person said."
    )
    static let supportedModes: IntentModes = .background

    @Parameter(
        title: "Units", description: "The number of whole units of insulin, from 1 to 60. Leave empty where a fraction was said.",
        inclusiveRange: (1, 60), requestValueDialog: Ask.dialog("dose", "units")
    )
    var units: Int
    @Parameter(title: "Kind", description: "Bolus or basal, only where the person said which. Leave empty otherwise.")
    var kind: InsulinKindSpoken?
    @Parameter(title: "Time", description: "When it was taken, in the person's words, such as twenty minutes ago. Leave empty for now.")
    var time: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$units) units of \(\.$kind) insulin") {
            \.$time
        }
    }

    @Dependency private var voice: VoiceServices

    var request: SpokenRequest { .dose(units: units, kind: kind?.kind, time: time) }

    func answer(_ missing: Missing) async throws -> ToolAnswer {
        switch missing {
        case .units: units = try await $units.requestValue(Ask.dialog("dose", "units"))
        case .kind: kind = try await $kind.requestValue(Ask.dialog("dose", "kind"))
        case .time: time = try await $time.requestValue(Ask.dialog("dose", "time"))
        default: return .cannot
        }
        return .put
    }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        Self.result(of: try await recorded(through: voice))
    }
}

@AppIntent(.tool)
struct RecordFoodIntent: AppIntent, RecordingTool {
    static let title: LocalizedStringResource = "Record food"
    static let description: IntentDescription? = IntentDescription(
        "Records a food or drink the person has had. Its carbohydrate is looked up from the person's own quick adds and from food tables, never guessed."
    )
    static let supportedModes: IntentModes = .background

    // There is no value for a carbohydrate figure or a weight: only the lookup may supply one (Q13).
    @Parameter(
        title: "Food",
        description: "The food or drink with its amount, in the person's own words, such as two slices of toast. Add no weight, count or figure they did not say.",
        requestValueDialog: Ask.dialog("food", "food")
    )
    var food: String
    @Parameter(title: "Place", description: "The restaurant, cafe or shop it came from, only where the person named one. Leave empty otherwise.")
    var place: String?
    @Parameter(title: "Time", description: "When it was eaten, in the person's words, such as an hour ago. Leave empty for now.")
    var time: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Record \(\.$food)") {
            \.$place
            \.$time
        }
    }

    @Dependency private var voice: VoiceServices

    var request: SpokenRequest { .food(phrase: food, place: place, time: time) }

    func answer(_ missing: Missing) async throws -> ToolAnswer {
        switch missing {
        case .time:
            time = try await $time.requestValue(Ask.dialog("food", "time"))
            return .put
        case .whichFood(let matches):
            guard let match = try await choose(among: matches, title: FoodRows.title) else { return .cannot }
            return .chose(.food(match))
        case .whichQuickAdd(let presets):
            guard let preset = try await choose(among: presets, title: { "\($0.name), \($0.carbs) g" }) else { return .cannot }
            return .chose(.quickAdd(preset))
        case .amount(let match):
            let said = try await $food.requestValue(Self.dialog("How much \(match.food)? Say its weight, such as 150 grams."))
            // An amount alone is put with the food already matched; anything else is a food said afresh.
            if let amount = Self.amountAlone(said, of: match.food) {
                food = match.food
                return .chose(.amount(amount))
            }
            food = said
            return .put
        default:
            return .cannot
        }
    }

    /// The amount where `said` is an amount and nothing else (`150 grams`), so that it is one of `food`.
    static func amountAlone(_ said: String, of food: String) -> FoodAmount? {
        // The name is read as the words said are, so a comma, a hyphen or a number word in it is the same in both.
        let (question, stated) = FoodPhrase.parse("\(said) of \(food)")
        guard stated == nil, question.food == FoodPhrase.parse("0 g of \(food)").question.food else { return nil }
        return question.amount
    }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let outcome = try await recorded(through: voice)
        // No source has the food: the tool for a stated figure takes over, asks for its grams and records them under the food's name (2.4).
        if case .needs(.carbohydrate(let food)) = outcome {
            // A stated figure outside its range arrives with no food, and is asked for again.
            let next = AddCarbohydrateIntent()
            next.name = food.isEmpty ? nil : food
            next.time = time
            let said = food.isEmpty ? ToolOutcome.nothingRecorded : "No source has \(food)."
            return .result(opensIntent: next, dialog: Self.dialog(said), snippetIntent: EmptySnippetIntent())
        }
        return Self.result(of: outcome)
    }
}

@AppIntent(.tool)
struct AddCarbohydrateIntent: AppIntent, RecordingTool {
    static let title: LocalizedStringResource = "Add carbohydrate"
    static let description: IntentDescription? = IntentDescription(
        "Records an amount of carbohydrate the person states in grams. Nothing is looked up."
    )
    static let supportedModes: IntentModes = .background

    @Parameter(
        title: "Grams", description: "The grams of carbohydrate the person stated, from 1 to 999. Never work it out from a food.",
        inclusiveRange: (1, 999), requestValueDialog: Ask.dialog("carbohydrate", "grams")
    )
    var grams: Int
    @Parameter(title: "Name", description: "What the food is called, where the person said. Leave empty otherwise.")
    var name: String?
    @Parameter(title: "Time", description: "When it was eaten, in the person's words, such as an hour ago. Leave empty for now.")
    var time: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$grams) grams of carbohydrate") {
            \.$name
            \.$time
        }
    }

    @Dependency private var voice: VoiceServices

    var request: SpokenRequest { .carbohydrate(grams: grams, name: name, time: time) }

    func answer(_ missing: Missing) async throws -> ToolAnswer {
        switch missing {
        case .carbohydrate: grams = try await $grams.requestValue(Ask.dialog("carbohydrate", "grams"))
        case .time: time = try await $time.requestValue(Ask.dialog("carbohydrate", "time"))
        default: return .cannot
        }
        return .put
    }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        Self.result(of: try await recorded(through: voice))
    }
}

@AppIntent(.tool)
struct RecordGlucoseIntent: AppIntent, RecordingTool {
    static let title: LocalizedStringResource = "Record glucose"
    static let description: IntentDescription? = IntentDescription("Records a blood glucose reading from a meter, in mmol/L.")
    static let supportedModes: IntentModes = .background

    @Parameter(
        title: "Value", description: "The reading in mmol/L, from 1.0 to 30.0, as the person said it.",
        inclusiveRange: (1.0, 30.0), requestValueDialog: Ask.dialog("glucose", "value")
    )
    var value: Double
    @Parameter(title: "Time", description: "When the reading was taken, in the person's words, such as ten minutes ago. Leave empty for now.")
    var time: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Record a glucose reading of \(\.$value)") {
            \.$time
        }
    }

    @Dependency private var voice: VoiceServices

    var request: SpokenRequest { .glucose(value: value, time: time) }

    func answer(_ missing: Missing) async throws -> ToolAnswer {
        switch missing {
        case .glucose: value = try await $value.requestValue(Ask.dialog("glucose", "value"))
        case .time: time = try await $time.requestValue(Ask.dialog("glucose", "time"))
        default: return .cannot
        }
        return .put
    }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        Self.result(of: try await recorded(through: voice))
    }
}

@AppIntent(.tool)
struct RecordActivityIntent: AppIntent, RecordingTool {
    static let title: LocalizedStringResource = "Record activity"
    static let description: IntentDescription? = IntentDescription(
        "Records exercise the person has done: its kind, and how long it lasted where they said."
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Kind", description: "The kind of exercise the person named.", requestValueDialog: Ask.dialog("activity", "kind"))
    var kind: ActivityKindSpoken
    @Parameter(
        title: "Minutes", description: "How long it lasted in minutes, from 1 to 999, only where the person said. Leave empty otherwise.",
        inclusiveRange: (1, 999)
    )
    var minutes: Int?
    @Parameter(title: "Time", description: "When it ended, in the person's words, such as an hour ago. Leave empty for now.")
    var time: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Record \(\.$kind)") {
            \.$minutes
            \.$time
        }
    }

    @Dependency private var voice: VoiceServices

    var request: SpokenRequest { .activity(kind: kind.kind, minutes: minutes, time: time) }

    func answer(_ missing: Missing) async throws -> ToolAnswer {
        switch missing {
        case .activityKind: kind = try await $kind.requestValue(Ask.dialog("activity", "kind"))
        case .time: time = try await $time.requestValue(Ask.dialog("activity", "time"))
        default: return .cannot
        }
        return .put
    }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        Self.result(of: try await recorded(through: voice))
    }
}

@AppIntent(.tool)
struct UndoLastRecordIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo last record"
    static let description: IntentDescription? = IntentDescription("Removes the last record that was made by voice.")
    static let supportedModes: IntentModes = .background

    static let nothingToUndo = "Nothing to undo."
    static let nothingRemoved = "Nothing was removed."

    @Dependency private var voice: VoiceServices

    /// What is said: the line of the record removed, as it was (5.2).
    static func run(through voice: VoiceServices) async -> String {
        do {
            guard let undone = try await voice.undoLast() else { return nothingToUndo }
            return "Removed: \(undone.line)"
        } catch {
            return nothingRemoved
        }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: await Self.run(through: voice))))
    }
}

@AppIntent(.tool)
struct SaveQuickAddIntent: AppIntent {
    static let title: LocalizedStringResource = "Save quick add"
    static let description: IntentDescription? = IntentDescription(
        "Saves the last meal or intake recorded as a quick add, so it can be recorded again by its name."
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Name", description: "The name for the quick add, where the person gave one. Leave empty otherwise.")
    var name: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Save the last meal as a quick add") {
            \.$name
        }
    }

    @Dependency private var voice: VoiceServices

    func perform() async throws -> some IntentResult & ProvidesDialog {
        while true {
            switch await QuickAddSaving.run(from: nil, name: name, through: voice) {
            case .said(let text): return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: text)))
            case .needsName: name = try await $name.requestValue(Ask.dialog("save quick add", "name"))
            }
        }
    }

    static func run(name: String?, through voice: VoiceServices) async -> QuickAddSaving {
        await QuickAddSaving.run(from: nil, name: name, through: voice)
    }
}

/// What saving a quick add from a record came to (9.1, 9.2).
nonisolated enum QuickAddSaving: Equatable, Sendable {
    /// `Saved: Muffin, 48 g carbohydrate`, or why nothing was saved.
    case said(String)
    /// The record has no name, or the one given is not one a quick add may have; nothing was saved.
    case needsName

    static let nothingToSave = "There is no meal or intake to save."
    static let nothingSaved = "Nothing was saved."

    /// `ref` nil is the stored meal or intake with the latest time.
    @MainActor
    static func run(from ref: RecordRef?, name: String?, through voice: VoiceServices) async -> QuickAddSaving {
        // A name a quick add may not have is asked for again (voice design, Error Handling).
        if let name, !(1...Presets.nameLimit ~= name.trimmingCharacters(in: .whitespacesAndNewlines).count) { return .needsName }
        do {
            let preset = try await voice.saveQuickAdd(from: ref, name: name)
            return .said("Saved: \(preset.name), \(preset.carbs) g carbohydrate")
        } catch QuickAddError.needsName {
            return .needsName
        } catch QuickAddError.noRecord {
            return .said(nothingToSave)
        } catch {
            return .said(nothingSaved)
        }
    }
}
