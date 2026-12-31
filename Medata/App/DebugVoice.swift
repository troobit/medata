#if DEBUG
import FoodLookup
import Foundation
import Records

/// Stand-ins for hearing and for the food lookup, so the UI tests can dictate with no microphone and look a
/// food up with no source (`MedataUITests/DictationTests`).
nonisolated enum DebugVoice {
    private static let kept = "debug.dictation"

    /// Keeps the text `MEDATA_DICTATION` gives in the settings, so a launch the test cannot give a variable, as
    /// from the Home Screen, hears it too, until a launch with `MEDATA_RESET_DEFAULTS`.
    static func keepDictationIfAsked() {
        if let asked = ProcessInfo.processInfo.environment["MEDATA_DICTATION"] {
            UserDefaults.standard.set(asked, forKey: kept)
        }
    }

    /// The transcriber `MEDATA_DICTATION` asks for. It hears that text as soon as it listens, and goes on
    /// listening until it is stopped. Sentences separated by `|` are heard one at each listening, the last again
    /// after that. The text `none` is a phone that transcribes no English: there is then no dictation.
    static let transcriber: (any Transcriber)? = UserDefaults.standard.string(forKey: kept).map {
        Fixed(sentences: $0.split(separator: "|").map(String.init))
    }

    /// Hands the record `MEDATA_ADJUST_RECORD` names (`event:<identity>` or `reading:<seq>`) to the Records page, as
    /// `Adjust` on a spoken record's card does.
    @MainActor
    static func adjustIfAsked(through voice: VoiceServices) {
        if let ref = ProcessInfo.processInfo.environment["MEDATA_ADJUST_RECORD"].flatMap(RecordRef.init(text:)) {
            voice.adjust(ref)
        }
    }

    /// The lookup `MEDATA_LOOKUP` asks for: a JSON list of `{ "food": …, "matches": [ … ] }`, each answering the
    /// question whose food is those words. One match is the answer, several are a choice, and a food not listed
    /// is one no source has. A match is `{ "food", "source", "kind", "per100", "protein", "fat", "serving" }`:
    /// grams of carbohydrate, protein and fat in 100 g, and the weight of a usual serving. `kind` is a
    /// `FoodSource.Kind`, `table` where absent. With no `serving`, a food said without its weight has no amount.
    static func lookupIfAsked() -> (any FoodLookingUp)? {
        guard let json = ProcessInfo.processInfo.environment["MEDATA_LOOKUP"],
            let foods = try? JSONDecoder().decode([Lookup.Food].self, from: Data(json.utf8))
        else { return nil }
        return Lookup(foods: foods)
    }

    private actor Fixed: Transcriber {
        nonisolated let denied: DictationObstacle? = nil
        private let sentences: [String]
        private var listened = 0
        private var stopping: AsyncStream<Never>.Continuation?

        init(sentences: [String]) {
            self.sentences = sentences
        }

        func transcribe(listening: @MainActor @Sendable () -> Void, heard: @MainActor @Sendable (String) -> Void) async throws {
            if sentences == ["none"] { throw DictationObstacle.noLanguage }
            let (stopped, stopping) = AsyncStream.makeStream(of: Never.self)
            self.stopping = stopping
            await listening()
            if !sentences.isEmpty {
                await heard(sentences[min(listened, sentences.count - 1)])
            }
            listened += 1
            for await _ in stopped {}
            try Task.checkCancellation()
        }

        func stop() {
            stopping?.finish()
        }
    }

    private struct Lookup: FoodLookingUp {
        struct Food: Decodable {
            var food: String
            var matches: [Match]
        }

        struct Match: Decodable {
            var food: String
            var source: String
            var kind: FoodSource.Kind?
            var per100: Double
            var protein: Double?
            var fat: Double?
            var serving: Double?
        }

        let foods: [Food]

        func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer] {
            questions.map { question in
                let matches = (foods.first { $0.food == question.food }?.matches ?? []).map { match(of: $0, for: question.amount) }
                return matches.count > 1 ? .choice(matches) : matches.first.map(FoodAnswer.match) ?? .none
            }
        }

        private func match(of match: Match, for amount: FoodAmount?) -> FoodMatch {
            let source = FoodSource(kind: match.kind ?? .table, name: match.source)
            let matched: MatchedAmount? =
                switch amount {
                case .grams(let grams): MatchedAmount(grams: grams, isStated: true, source: nil)
                case .count(let count, of: nil): match.serving.map { MatchedAmount(servings: count, grams: $0 * count, isStated: true, source: source) }
                case .count: nil
                case nil: match.serving.map { MatchedAmount(grams: $0, isStated: false, source: source) }
                }
            return FoodMatch(
                food: match.food, figure: .per100Grams(match.per100), protein: match.protein.map(NutrientFigure.per100Grams),
                fat: match.fat.map(NutrientFigure.per100Grams), source: source, amount: matched
            )
        }
    }
}
#endif
