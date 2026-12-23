import Foundation

/// Foods by name, with a search by word: what the change-food sheet and `Add a food` list (10.3, 10.12).
/// The names are folded and sorted once, because a sheet searches at each letter typed.
public struct FoodIndex: Sendable {
    /// The foods by name, each with its name as it is compared: without case or accents.
    private let entries: [(name: String, food: Food)]

    public init(_ foods: some Sequence<Food>) {
        entries = foods.map { (Self.folded($0.name), $0) }.sorted { ($0.name, $0.food.id) < ($1.name, $1.food.id) }
    }

    /// The foods of a kind, or of both with none, whose name holds every word of `text` in any order.
    /// Those whose name begins with the first word come before the rest. No word is every food.
    public func foods(_ kind: FoodKind? = nil, matching text: String = "") -> [Food] {
        // The keyboard types a curly apostrophe where CoFID has a straight one, so punctuation divides words.
        let words = Self.folded(text).split { $0.isWhitespace || $0.isPunctuation }
        let found = entries.filter { entry in
            (kind == nil || entry.food.kind == kind) && words.allSatisfy { entry.name.contains($0) }
        }
        guard let first = words.first else { return found.map(\.food) }
        return (found.filter { $0.name.hasPrefix(first) } + found.filter { !$0.name.hasPrefix(first) }).map(\.food)
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
