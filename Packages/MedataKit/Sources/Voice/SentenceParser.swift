import FoodLookup
import Foundation
import Records

/// Dictated text read into requests by a fixed grammar, with no language model: the same words always give
/// the same requests, and no number appears that was not said (voice design, Dictation on the entry sheet).
public struct SentenceParser: Sendable {
    /// One part of a sentence. `words` are the part as it was read: lower case, numbers as digits.
    public struct Parsed: Equatable, Sendable {
        /// Nil: these words are no request.
        public var request: SpokenRequest?
        public var words: String
    }

    private struct Said<Kind: Sendable>: Sendable {
        let words: [String]
        let kind: Kind
    }

    private let doseKinds: [Said<InsulinKind>]
    private let activityKinds: [Said<ActivityKind>]

    public init(catalogue: RequestCatalogue = .bundled) {
        doseKinds = Self.kinds(of: "dose", in: catalogue)
        activityKinds = Self.kinds(of: "activity", in: catalogue)
    }

    /// The requests of a sentence, in the order said. The sentence is cut at `and`, `then` and commas, and
    /// neighbouring foods joined by `and` are one phrase (`fish and chips`), unless the first has its own
    /// time or place.
    public func parse(_ text: String) -> [Parsed] {
        var parsed: [Parsed] = []
        var part: [String] = []
        var afterAnd = false
        for word in SpokenWords.read(text) + [","] {
            guard Self.cuts.contains(word) else {
                part.append(word)
                continue
            }
            if !part.isEmpty {
                let next = read(part)
                if afterAnd, case .food(let phrase, let place, let time) = next.request, let last = parsed.last,
                    case .food(let before, nil, nil) = last.request
                {
                    parsed[parsed.count - 1] = Parsed(
                        request: .food(phrase: before + " and " + phrase, place: place, time: time),
                        words: last.words + " and " + next.words
                    )
                } else {
                    parsed.append(next)
                }
                part = []
            }
            afterAnd = word == "and"
        }
        return parsed
    }

    // MARK: One part

    private static let cuts: Set = ["and", "then", ","]
    private static let commands: Set = ["add", "record", "log", "i", "had", "took", "ate", "drank", "just"]

    /// A part is read as the first of a dose, a glucose reading, an activity and a stated carbohydrate that
    /// accounts for every one of its words, and otherwise as a food. A time is taken from its end first.
    private func read(_ part: [String]) -> Parsed {
        var words = Array(part.drop { Self.commands.contains($0) })
        var time: String?
        if let start = words.indices.first(where: { SpokenTime.reads(Self.join(words[$0...])) }) {
            time = Self.join(words[start...])
            words.removeSubrange(start...)
        }
        let request =
            dose(words, time) ?? glucose(words, time) ?? activity(words, time) ?? carbohydrate(words, time) ?? food(words, time)
        return Parsed(request: request, words: Self.join(part[...]))
    }

    /// One number with `units`, or beside a kind word or one of its mishearings.
    private func dose(_ part: [String], _ time: String?) -> SpokenRequest? {
        var words = Words(part)
        let kind = words.take(oneOf: doseKinds)
        let unit = words.takeWord(in: ["unit", "units", "u"])
        let numbers = words.takeNumbers()
        words.drop(["of", "insulin", "a", "an", "the", "my", "dose"])
        guard words.isRead, numbers.count == 1, unit != nil || kind != nil else { return nil }
        return .dose(units: SpokenValue.whole(numbers[0], in: HandEntry.units), kind: kind, time: time)
    }

    private func glucose(_ part: [String], _ time: String?) -> SpokenRequest? {
        var words = Words(part)
        let cues = [["blood", "sugar"], ["blood", "glucose"], ["glucose"], ["reading"], ["mmol"], ["mmol/l"]]
        let cued = cues.map { words.take($0) }.contains(true)
        let numbers = words.takeNumbers()
        words.drop(["a", "of", "is", "was", "my", "the", "level"])
        guard cued, words.isRead, numbers.count == 1 else { return nil }
        return .glucose(value: SpokenValue.glucose(numbers[0]), time: time)
    }

    private func activity(_ part: [String], _ time: String?) -> SpokenRequest? {
        var words = Words(part)
        guard let kind = words.take(oneOf: activityKinds) else { return nil }
        let minutes = words.takeMinutes()
        words.drop(["a", "an", "of", "for", "the", "went", "did"])
        guard words.isRead else { return nil }
        return .activity(kind: kind, minutes: minutes.flatMap { SpokenValue.whole($0, in: HandEntry.minutes) }, time: time)
    }

    private func carbohydrate(_ part: [String], _ time: String?) -> SpokenRequest? {
        guard let grams = FoodPhrase.parse(Self.join(part[...])).statedCarbohydrate else { return nil }
        return .carbohydrate(grams: HandEntry.carbs ~= grams ? grams : nil, name: nil, time: time)
    }

    /// A place is the words after the last `from` or `at`. Words holding no food are no request.
    private func food(_ part: [String], _ time: String?) -> SpokenRequest? {
        var words = part
        var place: String?
        if let cut = words.lastIndex(where: { $0 == "from" || $0 == "at" }), cut > 0, cut < words.count - 1 {
            place = Self.join(words[(cut + 1)...])
            words.removeSubrange(cut...)
        }
        let phrase = Self.join(words[...])
        guard FoodPhrase.parse(phrase).question.food.contains(where: \.isLetter) else { return nil }
        return .food(phrase: phrase, place: place, time: time)
    }

    // MARK: Words

    private static func join(_ words: ArraySlice<String>) -> String {
        words.joined(separator: " ")
    }

    /// Each kind's words and mishearings from the description, the longest first, so `water polo` is found before `polo`.
    private static func kinds<Kind: RawRepresentable<String> & Sendable>(of request: String, in catalogue: RequestCatalogue) -> [Said<Kind>] {
        guard let value = catalogue.described(request)?.values.first(where: { $0.name == "kind" }) else { return [] }
        let said = (value.options ?? [:]).merging(value.heardAs ?? [:]) { $0 + $1 }
        return said.flatMap { key, phrases in
            Kind(rawValue: key).map { kind in phrases.map { Said(words: SpokenWords.read($0), kind: kind) } } ?? []
        }
        .sorted { ($1.words.count, $0.words.joined()) < ($0.words.count, $1.words.joined()) }
    }

    /// The words of a part, struck off as they are read.
    private struct Words {
        private var left: [String?]

        init(_ words: [String]) {
            left = words
        }

        var isRead: Bool { left.allSatisfy { $0 == nil } }

        /// Strikes off the first run of words equal to `phrase`.
        mutating func take(_ phrase: [String]) -> Bool {
            guard let start = left.indices.first(where: { left[$0...].starts(with: phrase.map(Optional.some)) }) else { return false }
            for index in start..<start + phrase.count { left[index] = nil }
            return true
        }

        mutating func take<Kind>(oneOf said: [Said<Kind>]) -> Kind? {
            for entry in said where take(entry.words) { return entry.kind }
            return nil
        }

        mutating func takeWord(in words: Set<String>) -> String? {
            guard let index = left.firstIndex(where: { $0.map(words.contains) ?? false }) else { return nil }
            defer { left[index] = nil }
            return left[index]
        }

        mutating func takeNumbers() -> [Double] {
            var numbers: [Double] = []
            for index in left.indices {
                guard let number = left[index].flatMap(Self.number) else { continue }
                numbers.append(number)
                left[index] = nil
            }
            return numbers
        }

        /// Strikes off a number, or `a` or `an`, with `minutes` or `hours` after it, and gives the minutes.
        mutating func takeMinutes() -> Double? {
            let units = ["minute": 1.0, "minutes": 1, "min": 1, "mins": 1, "hour": 60, "hours": 60, "hr": 60, "hrs": 60]
            for index in left.indices.dropFirst() {
                guard let unit = left[index].flatMap({ units[$0] }), let before = left[index - 1] else { continue }
                guard let count = Self.number(before) ?? (before == "a" || before == "an" ? 1 : nil) else { continue }
                left[index - 1] = nil
                left[index] = nil
                return count * unit
            }
            return nil
        }

        mutating func drop(_ fillers: Set<String>) {
            left = left.map { word in word.flatMap { fillers.contains($0) ? nil : $0 } }
        }

        private static func number(_ word: String) -> Double? {
            word.wholeMatch(of: /\d+(?:\.\d+)?/).flatMap { Double($0.output) }
        }
    }
}

// MARK: - A time as said

public enum SpokenTime {
    /// `now`, `twenty minutes ago`, `20 min ago`, `an hour ago`, `half an hour ago`, `at 14:05`, `at 2 pm`, `at half one`,
    /// and an ISO 8601 date and time, which with no zone is taken in `zone`. A clock time is today's, so one later than
    /// now is returned as later, for the resolver to refuse. An hour from 1 to 12 said with no `am` or `pm` and written
    /// with no leading zero is the later of its two times of day that is not later than now. Nil where the words are
    /// none of these.
    public static func parse(_ words: String, now: Date, zone: TimeZone) -> Date? {
        if let instant = iso(words.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), zone: zone) { return instant }
        let text = SpokenWords.digits(words)
        if text.wholeMatch(of: /(?:just |right )?now/) != nil { return now }
        if let ago = text.wholeMatch(of: /(?:(\d+(?:\.\d+)?)|(half an?)|an?) (minutes?|mins?|hours?|hrs?) ago/) {
            let count = ago.1.flatMap { Double($0) } ?? (ago.2 == nil ? 1 : 0.5)
            return now.addingTimeInterval(-count * (ago.3.hasPrefix("h") ? 3600 : 60))
        }
        return clock(text, now: now, zone: zone)
    }

    /// Whether the words are a time, whatever the clock.
    static func reads(_ words: String) -> Bool {
        parse(words, now: Date(timeIntervalSinceReferenceDate: 0), zone: .gmt) != nil
    }

    private static func clock(_ text: String, now: Date, zone: TimeZone) -> Date? {
        guard let said = text.wholeMatch(of: /(at )?(half (?:past )?)?(\d{1,2})(?::(\d{2}))?(?: (a|p)\.?m)?/),
            let hour = Int(said.3)
        else { return nil }
        let half = said.2 != nil
        // A number alone is no time; `half one` has no minutes of its own.
        guard said.1 != nil || half || said.4 != nil || said.5 != nil, !(half && said.4 != nil) else { return nil }
        let minute = half ? 30 : said.4.flatMap { Int($0) } ?? 0
        guard minute < 60 else { return nil }

        let hours: [Int]
        if let meridiem = said.5 {
            guard 1...12 ~= hour else { return nil }
            hours = [hour % 12 + (meridiem == "p" ? 12 : 0)]
        } else if 1...12 ~= hour, !said.3.hasPrefix("0") {
            hours = [hour % 12, hour % 12 + 12]
        } else {
            guard hour < 24 else { return nil }
            hours = [hour]
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let times = hours.compactMap { calendar.date(bySettingHour: $0, minute: minute, second: 0, of: now) }
        return times.last { $0 <= now } ?? times.first
    }

    private static func iso(_ text: String, zone: TimeZone) -> Date? {
        let local = Date.ISO8601FormatStyle(timeZone: zone).year().month().day().dateTimeSeparator(.standard)
            .time(includingFractionalSeconds: false)
        return (try? Date.ISO8601FormatStyle().parse(text))
            ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
            ?? (try? local.parse(text))
    }
}

// MARK: - A food as said

public enum FoodPhrase {
    /// The food without its amount, and the amount: `two muffins` is 2 of `muffins`, `150 grams of rice` is 150 g of
    /// `rice`, `two slices of toast` is 2 `slice` of `toast`, and `a muffin` is `muffin` with no amount. A volume is its
    /// count and unit. A phrase that begins by stating carbohydrate (`40 grams of carbs`) gives that figure and is no food.
    /// A figure that is not whole (`40.5 grams of carbs`) gives 0, which no record takes.
    public static func parse(_ phrase: String) -> (question: FoodQuestion, statedCarbohydrate: Int?) {
        let text = SpokenWords.digits(phrase)
        if let stated = text.prefixMatch(of: /(\d+(?:\.\d+)?) (?:(?:g|grams?) )?(?:of )?(?:carbs?|carbohydrates?)\b/), let grams = Double(stated.1) {
            // A fraction of a gram is no figure a record takes: 0 is outside the range, so the figure is asked for.
            return (FoodQuestion(food: text), Int(exactly: grams) ?? 0)
        }
        if let said = text.wholeMatch(of: /(\d+(?:\.\d+)?) (?:g|grams?) (?:of )?(.+)/), let grams = Double(said.1) {
            return (FoodQuestion(food: String(said.2), amount: .grams(grams)), nil)
        }
        if let said = text.wholeMatch(of: /(\d+(?:\.\d+)?|an?) ([a-z]+) of (.+)/) {
            return (FoodQuestion(food: String(said.3), amount: .count(Double(said.1) ?? 1, of: singular(String(said.2)))), nil)
        }
        if let said = text.wholeMatch(of: /(\d+(?:\.\d+)?) (.+)/), let count = Double(said.1) {
            return (FoodQuestion(food: String(said.2), amount: .count(count, of: nil)), nil)
        }
        if let said = text.wholeMatch(of: /(?:an?|the|some) (.+)/) {
            return (FoodQuestion(food: String(said.1)), nil)
        }
        return (FoodQuestion(food: text), nil)
    }

    private static func singular(_ unit: String) -> String {
        for ending in ["sses", "shes", "ches", "xes"] where unit.hasSuffix(ending) {
            return String(unit.dropLast(2))
        }
        return unit.hasSuffix("s") && !unit.hasSuffix("ss") ? String(unit.dropLast()) : unit
    }
}
