import AppIntents
import Foundation

// A trial of what Siri takes to the app without its name. It records nothing: each request that
// arrives is a line in Documents/voice-trial.txt.

nonisolated enum VoiceTrial {
    static func heard(_ line: String) {
        let file = URL.documentsDirectory.appending(path: "voice-trial.txt")
        let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try? (old + "\(Date.now.formatted(.iso8601))  \(line)\n").write(to: file, atomically: true, encoding: .utf8)
    }
}

nonisolated enum InsulinKindSpoken: String, AppEnum {
    case bolus, basal
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Insulin kind"
    static let caseDisplayRepresentations: [InsulinKindSpoken: DisplayRepresentation] = [
        .bolus: DisplayRepresentation(title: "Bolus", synonyms: ["mealtime insulin", "rapid insulin", "correction"]),
        .basal: DisplayRepresentation(title: "Basal", synonyms: ["background insulin", "long-acting insulin"]),
    ]
}

@AppIntent(.tool)
struct AddInsulinDoseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add insulin dose"
    static let description = IntentDescription(
        "Records an insulin dose the person has taken, in units, as a bolus or a basal dose. Use it for requests such as: add 4 units bolus, log 12 units basal, I took 3 units."
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Units", description: "The number of whole units of insulin, from 1 to 60", inclusiveRange: (1, 60), requestValueDialog: "How many units?")
    var units: Int

    @Parameter(title: "Kind", description: "Bolus for a meal or a correction, basal for background insulin", default: .bolus)
    var kind: InsulinKindSpoken

    func perform() async throws -> some IntentResult & ProvidesDialog {
        VoiceTrial.heard("dose units=\(units) kind=\(kind.rawValue)")
        return .result(dialog: "Trial heard \(units) units \(kind.rawValue).")
    }
}

@AppIntent(.tool)
struct RecordFoodIntent: AppIntent {
    static let title: LocalizedStringResource = "Record food"
    static let description = IntentDescription(
        "Records a food or drink the person is having, and looks up its carbohydrate. Use it for requests such as: record a muffin, I'm eating two slices of toast, add 150 grams of rice."
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Food", description: "The food or drink with its amount, in the person's own words, such as two slices of toast", requestValueDialog: "What are you having?")
    var food: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        VoiceTrial.heard("food \"\(food)\"")
        return .result(dialog: "Trial heard \(food).")
    }
}
