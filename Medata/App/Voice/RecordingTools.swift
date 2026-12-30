import AppIntents
import Dosing
import FoodLookup
import Foundation
import Records
import Training
import Voice

// The tools Siri and the user's own shortcuts record with (voice sections 1, 2 and 4, 5.2, 9.2, 10.2).
// The system reads their titles, descriptions, ranges and synonyms as the app is built, so those are written
// out here; they are those of `Requests.json`, and `RecordingToolTests` holds the two to each other. The
// questions are put as the app runs, and are read from the file. Each runs with the app closed
// or behind another, and opens nothing.

// MARK: What every recording tool does

/// One pass of a tool over its request.
nonisolated enum ToolOutcome: Equatable {
    case recorded(Recorded)
    /// The one value to ask for; nothing is recorded yet (1.2).
    case needs(Missing)
    /// Nothing was recorded, in words.
    case failed(String)
}

/// A tool that records. What was said is its values; what is missing it asks for, one value at a time.
nonisolated protocol RecordingTool: AppIntent {
    /// What was said, as the values hold it now.
    var request: SpokenRequest { get }
    /// Puts the question for a missing value. The answer goes into the tool's own value, or is returned
    /// where it is a choice among what was found.
    @MainActor func ask(for missing: Missing) async throws -> VoiceResolver.Choice?
}

@MainActor extension RecordingTool {
    /// Resolves the request and records it where it is complete. `heard` is what first arrived, for
    /// developer mode; it is left out where nothing has been asked.
    static func run(
        _ request: SpokenRequest, choosing choice: VoiceResolver.Choice? = nil, heard: Heard? = nil, through voice: VoiceServices
    ) async -> ToolOutcome {
        let nothing = "Nothing was recorded."
        guard let resolver = try? voice.resolver() else { return .failed(nothing) }
        let understood: Understood
        switch await resolver.resolve(request, choosing: choice) {
        case .needs(let missing): return .needs(missing)
        case .complete(let complete): understood = complete
        }
        do {
            return .recorded(try await voice.record(understood, heard: heard ?? Heard(request)))
        } catch EntryError.outOfRange {
            // A food no record may hold, such as one of 0 g whose source gives no protein or fat (Q27).
            guard case .intake(let intake) = understood, let match = intake.match else { return .failed(nothing) }
            return .failed("\(MealText.spoken(match, carbohydrate: intake.carbs)). \(nothing)")
        } catch {
            return .failed(nothing)
        }
    }

    /// Asks for what is missing until there is a record, and says and shows it.
    fileprivate func answer(through voice: VoiceServices) async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let heard = Heard(request)
        var choice: VoiceResolver.Choice?
        while true {
            switch await Self.run(request, choosing: choice, heard: heard, through: voice) {
            case .recorded(let recorded):
                if let question = recorded.question, await agrees(to: question, after: recorded.line) { voice.confirm(question) }
                return .result(dialog: "\(recorded.line)", snippetIntent: RecordCardIntent(record: recorded.ref.text))
            case .failed(let words):
                return .result(dialog: "\(words)")
            case .needs(.carbohydrate(let food)) where !(self is AddCarbohydrateIntent):
                // The figure is asked for by the tool that takes one: this one has nowhere to put it (Q13).
                voice.abandoned(request, heard: heard, at: .carbohydrate(food: food))
                let figure = AddCarbohydrateIntent(name: food.isEmpty ? nil : food, time: request.saidTime)
                return .result(opensIntent: figure, dialog: food.isEmpty ? "That is not a whole number of grams." : "No source has \(food).")
            case .needs(let missing):
                do {
                    choice = try await ask(for: missing)
                } catch {
                    voice.abandoned(request, heard: heard, at: missing)
                    throw error
                }
            }
        }
    }

    /// Whether the dose was the scheduled one (dosing 11.10). The dose is stored by now, so the question
    /// says so first. No answer is no.
    private func agrees(to question: ScheduleQuestion, after line: String) async -> Bool {
        (try? await pick(from: ["Yes", "No"], "\(line). \(question.text)")) == 0
    }

    /// Puts several matches or quick adds to the user, and gives the one chosen (2.1, 9.3).
    fileprivate func choose(among choices: [(title: String, choice: VoiceResolver.Choice)]) async throws -> VoiceResolver.Choice? {
        try await pick(from: choices.map(\.title), "Which one?").map { choices[$0].choice }
    }

    /// The position of the title the user picks.
    private func pick(from titles: [String], _ question: String) async throws -> Int? {
        let picked = try await requestChoice(between: titles.map(ToolChoice.option), dialog: "\(question)")
        return ToolChoice.index(of: picked, in: titles)
    }
}

/// The system gives back the option itself, so the choice is known by its title.
nonisolated enum ToolChoice {
    static func option(_ title: String) -> IntentChoiceOption { IntentChoiceOption(title: "\(title)") }
    static func index(of picked: IntentChoiceOption, in titles: [String]) -> Int? { titles.firstIndex { option($0) == picked } }
}

extension IntentDialog {
    /// The question `Requests.json` has for a value. Each tool names only values that have one.
    nonisolated static func asking(_ value: String, of request: String) -> IntentDialog {
        guard let ask = RequestCatalogue.bundled.described(request)?.values.first(where: { $0.name == value })?.ask else {
            fatalError("Requests.json has no question for the \(value) of \(request)")
        }
        return "\(ask)"
    }
}

extension Heard {
    /// Siri's values as they arrived, by their names in `Requests.json`. One not said is left out.
    nonisolated init(_ request: SpokenRequest) {
        func number(_ value: Int?) -> Detail.Value? { value.map { .number(Double($0)) } }
        func words(_ value: String?) -> Detail.Value? { value.map { .string($0) } }
        let values: [String: Detail.Value?] = switch request {
        case .dose(let units, let kind, let time): ["units": number(units), "kind": words(kind?.rawValue), "time": words(time)]
        case .food(let phrase, let place, let time): ["food": words(phrase), "place": words(place), "time": words(time)]
        case .carbohydrate(let grams, let name, let time): ["grams": number(grams), "name": words(name), "time": words(time)]
        case .glucose(let value, let time): ["value": value.map { .number($0) }, "time": words(time)]
        case .activity(let kind, let minutes, let time): ["kind": words(kind?.rawValue), "minutes": number(minutes), "time": words(time)]
        }
        self.init(route: .siri, received: values.compactMapValues(\.self))
    }
}

// MARK: Dose

nonisolated enum InsulinKindSpoken: String, AppEnum {
    case bolus, basal

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Kind"
    /// With the words each is said in and misheard as.
    static let caseDisplayRepresentations: [InsulinKindSpoken: DisplayRepresentation] = [
        .bolus: DisplayRepresentation(title: "Bolus", synonyms: ["mealtime insulin", "rapid insulin", "correction", "bose", "bolas"]),
        .basal: DisplayRepresentation(
            title: "Basal", synonyms: ["background insulin", "background", "long-acting insulin", "long-acting", "basil"]
        ),
    ]
}

@AppIntent(.tool)
struct AddInsulinDoseIntent: RecordingTool {
    static let title: LocalizedStringResource = "Add insulin dose"
    static let description: IntentDescription? = IntentDescription(
        "Records an insulin dose the person has taken, in whole units, as bolus or basal."
    )
    static let supportedModes: IntentModes = .background

    @Parameter(
        title: "Units", description: "The number of whole units of insulin, from 1 to 60. Leave empty where a fraction was said.",
        inclusiveRange: (1, 60), requestValueDialog: .asking("units", of: "dose")
    )
    var units: Int
    @Parameter(
        title: "Kind", description: "Bolus or basal, only where the person said which. Leave empty otherwise.",
        requestValueDialog: .asking("kind", of: "dose")
    )
    var kind: InsulinKindSpoken?
    @Parameter(
        title: "Time", description: "When it was taken, in the person's words, such as twenty minutes ago. Leave empty for now.",
        requestValueDialog: .asking("time", of: "dose")
    )
    var time: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$units) units \(\.$kind)") { \.$time }
    }

    @Dependency private var voice: VoiceServices

    var request: SpokenRequest { .dose(units: units, kind: kind.flatMap { InsulinKind(rawValue: $0.rawValue) }, time: time) }

    func ask(for missing: Missing) async throws -> VoiceResolver.Choice? {
        switch missing {
        case .kind: kind = try await $kind.requestValue(.asking("kind", of: "dose"))
        case .time: time = try await $time.requestValue(.asking("time", of: "dose"))
        default: units = try await $units.requestValue(.asking("units", of: "dose"))
        }
        return nil
    }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        try await answer(through: voice)
    }
}

// MARK: Food

/// It has no value a carbohydrate figure or a weight could be put in, so that only the lookup can give
/// one (Q13). The amount is in `food`, in the user's words.
@AppIntent(.tool)
struct RecordFoodIntent: RecordingTool {
    static let title: LocalizedStringResource = "Record food"
    static let description: IntentDescription? = IntentDescription(
        "Records a food or drink the person is having. Its carbohydrate is looked up."
    )
    static let supportedModes: IntentModes = .background

    @Parameter(
        title: "Food",
        description: "The food and any amount, in the person's words, such as two muffins or 150 grams of rice. Add no amount the person did not say.",
        requestValueDialog: .asking("food", of: "food")
    )
    var food: String
    @Parameter(title: "Place", description: "The shop, maker or restaurant it is from, only where the person said it. Leave empty otherwise.")
    var place: String?
    @Parameter(
        title: "Time", description: "When it was eaten, in the person's words, such as twenty minutes ago. Leave empty for now.",
        requestValueDialog: .asking("time", of: "food")
    )
    var time: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Record \(\.$food)") {
            \.$place
            \.$time
        }
    }

    @Dependency private var voice: VoiceServices

    var request: SpokenRequest { .food(phrase: food, place: place, time: time) }

    func ask(for missing: Missing) async throws -> VoiceResolver.Choice? {
        switch missing {
        case .time:
            time = try await $time.requestValue(.asking("time", of: "food"))
            return nil
        case .whichFood(let matches):
            return try await choose(among: matches.map { (MealText.option($0), .food($0)) })
        case .whichQuickAdd(let presets):
            return try await choose(among: presets.map { ("\($0.name), \($0.carbs) g", .quickAdd($0)) })
        case .amount(let match):
            let said = try await $food.requestValue("\(Self.amountQuestion(for: match))")
            if let amount = Self.amount(in: said) { return .amount(amount, of: match) }
            // More than an amount is the food said again.
            food = said
            return nil
        default:
            food = try await $food.requestValue(.asking("food", of: "food"))
            return nil
        }
    }

    /// A figure for a serving takes a count, and one for 100 g a weight.
    static func amountQuestion(for match: FoodMatch) -> String {
        switch match.figure {
        case .per100Grams: "How much \(match.food)? Say its weight, such as 150 grams."
        case .perServing: "How many servings of \(match.food)?"
        }
    }

    /// The amount, where the words are nothing else.
    static func amount(in words: String) -> FoodAmount? {
        let question = FoodPhrase.parse(words).question
        return question.food.isEmpty ? question.amount : nil
    }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        try await answer(through: voice)
    }
}

@AppIntent(.tool)
struct AddCarbohydrateIntent: RecordingTool {
    static let title: LocalizedStringResource = "Add carbohydrate"
    static let description: IntentDescription? = IntentDescription(
        "Records an amount of carbohydrate the person states in grams. Nothing is looked up."
    )
    static let supportedModes: IntentModes = .background

    @Parameter(
        title: "Grams", description: "The grams of carbohydrate the person said, from 1 to 999. Never worked out from a food.",
        inclusiveRange: (1, 999), requestValueDialog: .asking("grams", of: "carbohydrate")
    )
    var grams: Int
    @Parameter(title: "Name", description: "What was eaten, only where the person said it. Leave empty otherwise.")
    var name: String?
    @Parameter(
        title: "Time", description: "When it was eaten, in the person's words, such as twenty minutes ago. Leave empty for now.",
        requestValueDialog: .asking("time", of: "carbohydrate")
    )
    var time: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$grams) grams of carbohydrate") {
            \.$name
            \.$time
        }
    }

    @Dependency private var voice: VoiceServices

    init() {}

    /// For a food no source has: the grams are left to be asked for (2.4).
    init(name: String?, time: String?) {
        self.name = name
        self.time = time
    }

    var request: SpokenRequest { .carbohydrate(grams: grams, name: name, time: time) }

    func ask(for missing: Missing) async throws -> VoiceResolver.Choice? {
        switch missing {
        case .time: time = try await $time.requestValue(.asking("time", of: "carbohydrate"))
        default: grams = try await $grams.requestValue(.asking("grams", of: "carbohydrate"))
        }
        return nil
    }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        try await answer(through: voice)
    }
}

// MARK: Glucose and activity

@AppIntent(.tool)
struct RecordGlucoseIntent: RecordingTool {
    static let title: LocalizedStringResource = "Record glucose"
    static let description: IntentDescription? = IntentDescription("Records a glucose reading from a meter, in mmol/L.")
    static let supportedModes: IntentModes = .background

    @Parameter(
        title: "Value", description: "The reading in mmol/L, from 1.0 to 30.0.", inclusiveRange: (1.0, 30.0),
        requestValueDialog: .asking("value", of: "glucose")
    )
    var value: Double
    @Parameter(
        title: "Time", description: "When it was measured, in the person's words, such as twenty minutes ago. Leave empty for now.",
        requestValueDialog: .asking("time", of: "glucose")
    )
    var time: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Record \(\.$value) mmol/L") { \.$time }
    }

    @Dependency private var voice: VoiceServices

    var request: SpokenRequest { .glucose(value: value, time: time) }

    func ask(for missing: Missing) async throws -> VoiceResolver.Choice? {
        switch missing {
        case .time: time = try await $time.requestValue(.asking("time", of: "glucose"))
        default: value = try await $value.requestValue(.asking("value", of: "glucose"))
        }
        return nil
    }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        try await answer(through: voice)
    }
}

nonisolated enum ActivityKindSpoken: String, AppEnum {
    case swim, waterPolo = "water polo", cycle, run, walk, gym, other

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Activity"
    static let caseDisplayRepresentations: [ActivityKindSpoken: DisplayRepresentation] = [
        .swim: DisplayRepresentation(title: "Swim", synonyms: ["swimming", "swam"]),
        .waterPolo: DisplayRepresentation(title: "Water polo"),
        .cycle: DisplayRepresentation(title: "Cycle", synonyms: ["cycling", "cycled", "bike ride"]),
        .run: DisplayRepresentation(title: "Run", synonyms: ["running", "ran", "jog"]),
        .walk: DisplayRepresentation(title: "Walk", synonyms: ["walking", "walked"]),
        .gym: DisplayRepresentation(title: "Gym", synonyms: ["workout", "weights"]),
        .other: DisplayRepresentation(title: "Other", synonyms: ["other activity", "exercise"]),
    ]
}

@AppIntent(.tool)
struct RecordActivityIntent: RecordingTool {
    static let title: LocalizedStringResource = "Record activity"
    static let description: IntentDescription? = IntentDescription(
        "Records an activity the person has finished, with its minutes where they were said."
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Kind", description: "The activity the person said.", requestValueDialog: .asking("kind", of: "activity"))
    var kind: ActivityKindSpoken
    @Parameter(
        title: "Minutes",
        description: "How long it lasted in whole minutes, from 1 to 999, only where the person said it. Leave empty otherwise.",
        inclusiveRange: (1, 999)
    )
    var minutes: Int?
    @Parameter(
        title: "Time", description: "When it ended, in the person's words, such as twenty minutes ago. Leave empty for now.",
        requestValueDialog: .asking("time", of: "activity")
    )
    var time: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Record \(\.$kind)") {
            \.$minutes
            \.$time
        }
    }

    @Dependency private var voice: VoiceServices

    var request: SpokenRequest { .activity(kind: ActivityKind(rawValue: kind.rawValue), minutes: minutes, time: time) }

    func ask(for missing: Missing) async throws -> VoiceResolver.Choice? {
        switch missing {
        case .time: time = try await $time.requestValue(.asking("time", of: "activity"))
        default: kind = try await $kind.requestValue(.asking("kind", of: "activity"))
        }
        return nil
    }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        try await answer(through: voice)
    }
}

// MARK: Undo and quick adds

@AppIntent(.tool)
struct UndoLastRecordIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo last record"
    static let description: IntentDescription? = IntentDescription("Removes the last record made by voice.")
    static let supportedModes: IntentModes = .background

    static var parameterSummary: some ParameterSummary { Summary("Undo the last record") }

    @Dependency private var voice: VoiceServices

    static func run(through voice: VoiceServices) async -> String {
        do {
            return try await voice.undoLast().map { "Removed: \($0.line)" } ?? "Nothing to undo."
        } catch {
            return "Nothing was removed."
        }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(await Self.run(through: voice))")
    }
}

/// What saving a quick add came to, for the tool and for the card's button.
nonisolated enum QuickAddOutcome: Equatable {
    case said(String)
    /// The record has no name, or the one given is no quick add's.
    case needsName

    /// `ref` nil is the meal or intake with the latest time (9.2).
    @MainActor
    static func save(from ref: RecordRef?, name: String?, through voice: VoiceServices) async -> QuickAddOutcome {
        do {
            let saved = try await voice.saveQuickAdd(from: ref, name: name)
            return .said("Saved: \(saved.name), \(saved.carbs) g carbohydrate")
        } catch QuickAddError.needsName {
            return .needsName
        } catch QuickAddError.noRecord {
            return .said("There is no meal or carbohydrate to save.")
        } catch {
            return .said("Nothing was saved.")
        }
    }
}

@AppIntent(.tool)
struct SaveQuickAddIntent: AppIntent {
    static let title: LocalizedStringResource = "Save quick add"
    static let description: IntentDescription? = IntentDescription(
        "Keeps the last meal or intake as a quick add, to be recorded again by its name."
    )
    static let supportedModes: IntentModes = .background

    @Parameter(
        title: "Name", description: "The name for the quick add, only where the person said one. Leave empty otherwise.",
        requestValueDialog: .asking("name", of: "save quick add")
    )
    var name: String?

    static var parameterSummary: some ParameterSummary { Summary("Save the last meal as a quick add") { \.$name } }

    @Dependency private var voice: VoiceServices

    static func run(_ name: String?, through voice: VoiceServices) async -> QuickAddOutcome {
        await .save(from: nil, name: name, through: voice)
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        while true {
            switch await Self.run(name, through: voice) {
            case .said(let words): return .result(dialog: "\(words)")
            case .needsName: name = try await $name.requestValue(.asking("name", of: "save quick add"))
            }
        }
    }
}
