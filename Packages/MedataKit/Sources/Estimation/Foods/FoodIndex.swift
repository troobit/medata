import Foundation

/// Foods by name, with a search by word: what the change-food sheet and `Add a food` list (10.3, 10.12).
/// The names are folded and sorted once, because a sheet searches at each letter typed.
public struct FoodIndex: Sendable {
    private struct Entry {
        /// The name as it is compared: without case or accents.
        var name: String
        /// The name's `words`.
        var words: [String]
        /// Its place among the foods as they were given.
        var place: Int
        var food: Food
    }

    /// The foods by name.
    private let entries: [Entry]

    public init(_ foods: some Sequence<Food>) {
        entries = foods.enumerated()
            .map { Entry(name: Self.folded($1.name), words: Self.words($1.name), place: $0, food: $1) }
            .sorted { ($0.name, $0.food.id) < ($1.name, $1.food.id) }
    }

    /// The words of a description or a name, as they are compared whole (lookup 3.1): without case
    /// or accents, divided at anything but letters and digits, the small words dropped and a plural
    /// made singular.
    public static func words(_ text: String) -> [String] {
        folded(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { !dropped.contains($0) }
            .map(singular)
    }

    /// The foods whose name holds every word of the description, whole and in any order. Where a
    /// name is exactly those words, the foods of that name alone. Best first: by the words of the
    /// name the description does not have, then the food list's foods, then the order given.
    public func foods(named description: String) -> [Food] {
        let words = Self.words(description)
        guard !words.isEmpty else { return [] }
        let asked = words.sorted()
        var found = entries.filter { entry in words.allSatisfy(entry.words.contains) }
        let exact = found.filter { $0.words.sorted() == asked }
        if !exact.isEmpty { found = exact }
        func rank(_ entry: Entry) -> (Int, Int, Int) {
            (entry.words.count { !words.contains($0) }, FoodList.index(of: entry.food.id) == nil ? 1 : 0, entry.place)
        }
        return found.map { (rank($0), $0.food) }.sorted { $0.0 < $1.0 }.map(\.1)
    }

    private static let dropped: Set = ["a", "an", "the", "of", "some", "and", "with"]

    /// Words whose singular ends in an `e` that the rule would take with the plural's `s`.
    private static let endingInE: Set = ["pie", "cookie", "brownie", "smoothie", "cheese", "quiche", "brioche", "mousse"]

    private static func singular(_ word: String) -> String {
        if word.hasSuffix("s"), endingInE.contains(String(word.dropLast())) { return String(word.dropLast()) }
        if word.hasSuffix("ies") { return word.dropLast(3) + "y" }
        if ["ses", "xes", "ches", "shes", "oes"].contains(where: word.hasSuffix) { return String(word.dropLast(2)) }
        // `glass` keeps its own `s`, so that it is the singular of `glasses`.
        if word.count >= 4, word.hasSuffix("s"), !word.hasSuffix("ss") { return String(word.dropLast()) }
        return word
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
