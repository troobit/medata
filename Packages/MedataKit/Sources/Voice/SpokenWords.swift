import Foundation

/// One word, number or mark of a sentence, with its place in the text, so that a food keeps the
/// user's own spelling.
struct SpokenWord {
    var range: Range<String.Index>
    /// Lower case.
    var text: String
    /// Set for a number in digits or words. Not a number (`nan`) where there are digits that are no
    /// single number, such as `4,5` and `14:05`, so that nobody takes the rest for the whole.
    var number: Double?
    /// Set for a length of time, in minutes: `an hour and a half`.
    var minutes: Double?
    /// Part of the time the record is for: `twenty minutes ago`.
    var isTime = false

    /// Where a sentence may be cut into records.
    var isCut: Bool { Self.marks.contains(text) || text == "and" || text == "then" }
    var isMark: Bool { Self.marks.contains(text) }

    private static let marks: Set = [",", ";", ".", "!", "?"]
}

/// Text to words, with number words read. `NumberFormatter` is not used: it reads `twenty four` as
/// 2004 and does not read `a hundred and fifty` or `four and a half`.
enum SpokenWords {
    static func read(_ text: String) -> [SpokenWord] {
        foldNumbers(split(text))
    }

    /// The words of a phrase, without numbers read: `long-acting` is `long`, `acting`.
    static func plain(_ text: String) -> [String] {
        split(text).map(\.text)
    }

    /// Whether `phrase` is in `words`, whole and in order.
    static func contain(_ words: [SpokenWord], _ phrase: [String]) -> Bool {
        !phrase.isEmpty && words.indices.contains { starts(words, at: $0, with: phrase) }
    }

    static func starts(_ words: [SpokenWord], at index: Int, with phrase: [String]) -> Bool {
        words[index...].prefix(phrase.count).map(\.text) == phrase
    }

    private static func split(_ text: String) -> [SpokenWord] {
        // `[0-9]`, as `\d` also takes `½`. `a.m.` before single words; digits with what joins them; letters with apostrophes.
        let pattern = /[ap]\.m\b\.?|[0-9]+(?:[.,:\/][0-9]+)*|\.[0-9]+|[½¼¾]|\p{L}+(?:['’]\p{L}+)*|[,;.!?&]/.ignoresCase()
        return text.matches(of: pattern).map { match in
            var word = text[match.range].lowercased().replacing("’", with: "'")
            if word == "&" { word = "and" }
            if word.hasPrefix("a.m") { word = "am" }
            if word.hasPrefix("p.m") { word = "pm" }
            return SpokenWord(range: match.range, text: word, number: digits(word))
        }
    }

    private static let fractions = ["½": 0.5, "¼": 0.25, "¾": 0.75, "1/2": 0.5, "1/4": 0.25, "3/4": 0.75]

    private static func digits(_ word: String) -> Double? {
        if let fraction = fractions[word] { return fraction }
        guard word.contains(/[0-9]/) else { return nil }
        if word.wholeMatch(of: /[0-9]{1,3}(?:,[0-9]{3})+/) != nil { return Double(word.replacing(",", with: "")) }
        return Double(word) ?? .nan
    }

    // MARK: Number words

    private static let ones: [String: Double] = [
        "zero": 0, "nought": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Double] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]

    private static func foldNumbers(_ words: [SpokenWord]) -> [SpokenWord] {
        var folded: [SpokenWord] = [], index = 0
        while index < words.count {
            guard let (value, end) = number(words, at: index) else {
                folded.append(words[index])
                index += 1
                continue
            }
            folded.append(join(words[index..<end]) { $0.number = value })
            index = end
        }
        return folded
    }

    /// Several words as one, its text theirs with spaces.
    static func join(_ words: ArraySlice<SpokenWord>, _ change: (inout SpokenWord) -> Void) -> SpokenWord {
        var word = SpokenWord(
            range: words.first!.range.lowerBound..<words.last!.range.upperBound,
            text: words.map(\.text).joined(separator: " ")
        )
        change(&word)
        return word
    }

    /// The number that starts at `index`, and the index after it.
    private static func number(_ words: [SpokenWord], at index: Int) -> (Double, Int)? {
        func text(_ index: Int) -> String? { index < words.count ? words[index].text : nil }
        func isFraction(_ index: Int) -> Bool { text(index).map { fractions[$0] != nil } ?? false }

        if isFraction(index) { return (words[index].number!, index + 1) }
        // `point five`, with no whole part said.
        if text(index) == "point", let (value, end) = decimals(words, at: index + 1) { return (value, end) }
        guard var (value, end) = whole(words, at: index) else { return nil }
        if text(end) == "point", let (part, next) = decimals(words, at: end + 1) {
            return (value == value.rounded() ? value + part : .nan, next)
        }
        guard value == value.rounded() else { return (value, end) }
        // `4 1/2`, `4½`, `four and a half`.
        if isFraction(end) { return (value + words[end].number!, end + 1) }
        if text(end) == "and" {
            if isFraction(end + 1) { return (value + words[end + 1].number!, end + 2) }
            for (words, part) in [(["a", "half"], 0.5), (["a", "quarter"], 0.25), (["three", "quarters"], 0.75)]
            where [text(end + 1), text(end + 2)] == words {
                value += part
                end += 3
                break
            }
        }
        return (value, end)
    }

    /// `6`, `twenty four`, `a hundred and fifty`, `two thousand one hundred`.
    private static func whole(_ words: [SpokenWord], at index: Int) -> (Double, Int)? {
        func text(_ index: Int) -> String? { index < words.count ? words[index].text : nil }
        let scales: [String: Double] = ["hundred": 100, "thousand": 1000]

        var value: Double, end: Int
        if text(index) == "a", let next = text(index + 1), scales[next] != nil {
            (value, end) = (1, index + 1)
        } else if let small = belowHundred(words, at: index) ?? words[index].number.map({ ($0, index + 1) }) {
            (value, end) = small
        } else if scales[words[index].text] != nil {
            // `hundred` with nothing before it says no number.
            return (.nan, index + 1)
        } else {
            return nil
        }
        while let scale = text(end).flatMap({ scales[$0] }) {
            value *= scale
            end += 1
            let next = text(end) == "and" ? end + 1 : end
            guard next < words.count, let (rest, after) = belowHundred(words, at: next) else { continue }
            if text(after) == "hundred" {
                // `two thousand one hundred`
                value += rest * 100
                end = after + 1
            } else {
                value += rest
                end = after
            }
        }
        return (value, end)
    }

    private static func belowHundred(_ words: [SpokenWord], at index: Int) -> (Double, Int)? {
        let word = words[index]
        if let ten = tens[word.text] {
            if index + 1 < words.count, let one = ones[words[index + 1].text], 1...9 ~= one { return (ten + one, index + 2) }
            return (ten, index + 1)
        }
        if let one = ones[word.text] { return (one, index + 1) }
        guard let number = word.number, number < 100, word.text.allSatisfy(\.isNumber) else { return nil }
        return (number, index + 1)
    }

    /// What follows `point`: `four`, `two five`, `25`.
    private static func decimals(_ words: [SpokenWord], at index: Int) -> (Double, Int)? {
        var text = "", end = index
        while end < words.count {
            let zero = words[end].text == "oh" || words[end].text == "o"
            guard let (value, next) = zero ? (0, end + 1) : belowHundred(words, at: end), text.isEmpty || value < 10 else { break }
            text += words[end].number == nil ? String(Int(value)) : words[end].text
            end = next
        }
        return Double("0." + text).flatMap { text.isEmpty ? nil : ($0, end) }
    }
}
