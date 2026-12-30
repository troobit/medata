import Foundation

/// Foods by name, with two searches: by the letters typed, for the change-food sheet and `Add a food`
/// (10.3, 10.12), and by whole words, for the food lookup. The names are folded and sorted once,
/// because a sheet searches at each letter typed.
public struct FoodIndex: Sendable {
    /// The foods by name, each with its name as it is compared: without case or accents.
    private let entries: [Entry]

    private struct Entry {
        var name: String
        var words: [String]
        var food: Food
        /// The food's place in what the index was made from.
        var place: Int
    }

    public init(_ foods: some Sequence<Food>) {
        entries = foods.enumerated().map { Entry(name: Self.folded($1.name), words: Self.words($1.name), food: $1, place: $0) }
            .sorted { ($0.name, $0.food.id) < ($1.name, $1.food.id) }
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

    /// The foods whose name holds every word of the description, whole and in any order: those whose
    /// name is those words and no other where there are any, and otherwise all, best first. The best
    /// has the fewest words the description lacks; then the food list's foods come before the rest,
    /// and then the order the index was made in decides.
    public func foods(named description: String) -> [Food] {
        let asked = Set(Self.words(description))
        guard !asked.isEmpty else { return [] }
        let found = entries.compactMap { entry -> (rank: (Int, Int, Int), food: Food)? in
            guard asked.isSubset(of: entry.words) else { return nil }
            let further = entry.words.count { !asked.contains($0) }
            return ((further, FoodList.index(of: entry.food.id) == nil ? 1 : 0, entry.place), entry.food)
        }.sorted { $0.rank < $1.rank }
        let exact = found.prefix { $0.rank.0 == 0 }
        return (exact.isEmpty ? found[...] : exact).map(\.food)
    }

    /// The words of a description or a name as they are compared whole: without case, accents,
    /// punctuation or symbols, each in the singular, and without words that name no food. A possessive is
    /// the word with an `s`, so `Sainsbury's` and `Sainsburys` are the same.
    public static func words(_ text: String) -> [String] {
        folded(text).replacing("'s", with: "s").replacing("’s", with: "s").split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !unnaming.contains($0) }.map(singular)
    }

    private static let unnaming: Set = ["a", "an", "the", "of", "some", "and", "with"]

    /// One rule for a singular and its plural, so that both come out the same: `berry` for `berries`,
    /// `sandwich` for `sandwiches`, `potato` for `potatoes`, and `py` for `pie` and `pies`.
    private static func singular(_ word: String) -> String {
        let one = word.count >= 4 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word
        if one.hasSuffix("ie") { return one.dropLast(2) + "y" }
        return ["che", "she", "xe", "sse", "oe"].contains(where: one.hasSuffix) ? String(one.dropLast()) : one
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
