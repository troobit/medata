#if DEBUG
import FoodLookup
import Foundation

/// What a Debug build hears and finds when a UI test gives it: the simulator has no speech language,
/// and a test's foods are its own.
nonisolated enum DebugVoice {
    /// Hears the words `MEDATA_DICTATION` holds at each use, at once, and then nothing.
    static func transcriberIfAsked() -> (any Transcriber)? {
        ProcessInfo.processInfo.environment["MEDATA_DICTATION"].map(FixedTranscriber.init)
    }

    private actor FixedTranscriber: Transcriber {
        nonisolated let denied: DictationObstacle? = nil
        private let words: String
        private var stopping: AsyncStream<Never>.Continuation?

        init(words: String) { self.words = words }

        func transcribe(listening: @MainActor @Sendable () -> Void, heard: @MainActor @Sendable (String) -> Void) async throws {
            let (stopped, stopping) = AsyncStream.makeStream(of: Never.self)
            self.stopping = stopping
            await listening()
            await heard(words)
            for await _ in stopped {}
            try Task.checkCancellation()
        }

        func stop() { stopping?.finish() }
    }

    /// A lookup that answers from the JSON list `MEDATA_LOOKUP` holds. Each entry is one match for the
    /// food `for`; two entries for one food are a choice, and a food with none has no source.
    static func lookupIfAsked() -> (any FoodLookingUp)? {
        guard let json = ProcessInfo.processInfo.environment["MEDATA_LOOKUP"],
              let entries = try? JSONDecoder().decode([Entry].self, from: Data(json.utf8))
        else { return nil }
        return FixedLookup(entries: entries)
    }

    private struct Entry: Decodable {
        /// The food as asked for, and the name of the one found.
        let `for`: String, food: String
        /// Grams per 100 g; for a quick add, the preset itself has the figures.
        let carbs: Double, protein: Double?, fat: Double?
        /// The usual serving's weight.
        let grams: Double?
        /// `table` where it is left out.
        let kind: FoodSource.Kind?

        func match(_ amount: FoodAmount?) -> FoodMatch {
            let source = FoodSource(kind: kind ?? .table, name: kind == .quickAdd ? "Quick add" : "CoFID 2021")
            var matched = grams.map { MatchedAmount(grams: $0, isStated: false, source: source) }
            switch amount {
            case .grams(let said): matched = MatchedAmount(grams: said, isStated: true, source: nil)
            case .count(let count, of: nil): matched = grams.map { MatchedAmount(servings: count, grams: count * $0, isStated: true, source: source) }
            case .count, nil: break
            }
            return FoodMatch(
                food: food, figure: .per100Grams(carbs), protein: protein.map { .per100Grams($0) }, fat: fat.map { .per100Grams($0) },
                source: source, amount: matched
            )
        }
    }

    private struct FixedLookup: FoodLookingUp {
        let entries: [Entry]

        func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer] {
            questions.map { question in
                let matches = entries.filter { $0.for == question.food }.map { $0.match(question.amount) }
                return matches.count > 1 ? .choice(matches) : matches.first.map(FoodAnswer.match) ?? .none
            }
        }
    }
}
#endif
