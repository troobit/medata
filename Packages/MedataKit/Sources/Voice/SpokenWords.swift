import Foundation

/// The words of a sentence as every reader of voice takes them: lower case, with numbers as digits.
enum SpokenWords {
    /// `Four and a half units, bolus.` gives `4.5`, `units`, `,`, `bolus`. A comma is a word of its own.
    ///
    /// Number words are read by the table below, not by `NumberFormatter`, whose spell-out style reads
    /// `twenty five` as 2005 and does not read `a hundred and fifty`. Two numbers side by side stay two.
    static func read(_ text: String) -> [String] {
        let plain = text.lowercased()
            .replacing(/(\d),(\d{3})/) { "\($0.1)\($0.2)" }  // 1,200
            .replacing("-", with: " ")  // twenty-five, long-acting
            .replacing(/(\d)([a-z])/) { "\($0.1) \($0.2)" }  // 4u, 150g, 2pm
            .replacing(",", with: " , ")
        let words = plain.split(whereSeparator: \.isWhitespace).compactMap { word -> String? in
            var word = String(word)
            while let last = word.last, ".?!;:".contains(last) { word.removeLast() }
            return word.isEmpty ? nil : word
        }

        var read: [String] = []
        var index = 0
        while index < words.count {
            if let number = number(in: words, at: index) {
                read.append(number.digits)
                index = number.next
            } else {
                read.append(words[index])
                index += 1
            }
        }
        return halves(read)
    }

    /// The words of `read`, joined by spaces.
    static func digits(_ text: String) -> String {
        read(text).joined(separator: " ")
    }

    // MARK: Private

    private static let small = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]

    private enum Last { case nothing, small, tens, hundred, thousand }

    /// The number whose words begin at `start`, as digits, and the index after it.
    private static func number(in words: [String], at start: Int) -> (digits: String, next: Int)? {
        var index = start
        var total = 0
        var group = 0
        var last = Last.nothing
        func word(_ offset: Int = 0) -> String? {
            words.indices.contains(index + offset) ? words[index + offset] : nil
        }

        // `a hundred`, `a thousand`.
        if word() == "a", let next = word(1), next == "hundred" || next == "thousand" {
            group = 1
            last = .small
            index += 1
        }
        while let current = word() {
            let opens = last == .nothing || last == .hundred || last == .thousand
            if let value = small[current], opens || (last == .tens && 1...9 ~= value) {
                group += value
                last = .small
            } else if let value = tens[current], opens {
                group += value
                last = .tens
            } else if current == "hundred", last == .small, 1...99 ~= group {
                group *= 100
                last = .hundred
            } else if current == "thousand", last != .nothing, last != .thousand, group > 0 {
                total += group * 1000
                group = 0
                last = .thousand
            } else if current == "and", last == .hundred || last == .thousand, let next = word(1),
                small[next] != nil || tens[next] != nil
            {
                // `a hundred and fifty`
            } else {
                break
            }
            index += 1
        }
        guard last != .nothing else { return nil }

        var digits = String(total + group)
        if word() == "point" {
            var decimals = ""
            while let digit = word(decimals.count + 1).flatMap({ small[$0] }), digit < 10 {
                decimals += String(digit)
            }
            if !decimals.isEmpty {
                digits += "." + decimals
                index += decimals.count + 1
            }
        }
        return (digits, index)
    }

    /// `4 and a half` is `4.5`.
    private static func halves(_ words: [String]) -> [String] {
        var words = words
        var index = 0
        while index + 3 < words.count {
            if words[index].wholeMatch(of: /\d+/) != nil, Array(words[index + 1...index + 3]) == ["and", "a", "half"] {
                words.replaceSubrange(index...index + 3, with: [words[index] + ".5"])
            }
            index += 1
        }
        return words
    }
}
