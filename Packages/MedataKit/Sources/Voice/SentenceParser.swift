import FoodLookup
import Foundation
import Records

/// Text to requests by a fixed grammar, so the same words always give the same request (Q12).
/// Where the words could mean two things, the value is left nil: a number or a kind is never guessed.
public struct SentenceParser: Sendable {
    /// One record of a sentence, or words that are none.
    public struct Parsed: Equatable, Sendable {
        /// Nil: these words are no request.
        public var request: SpokenRequest?
        /// The part of the sentence this came from.
        public var words: String
        /// The foods of a joined phrase one by one (`fish`, `chips`), to look up where nothing has
        /// the whole (`fish and chips`). Empty for anything else.
        public var parts: [Parsed]

        public init(request: SpokenRequest?, words: String, parts: [Parsed] = []) {
            self.request = request
            self.words = words
            self.parts = parts
        }
    }

    private let kinds: [Kind<InsulinKind>]
    private let activities: [Kind<ActivityKind>]
    /// The words that begin a request which records nothing, such as `undo that`.
    private let commands: Set<String>

    /// The words for one kind.
    private struct Kind<Value: Sendable>: Sendable {
        var value: Value
        var phrases: [[String]]
        var misheard: [[String]]
    }

    public init(catalogue: RequestCatalogue = .bundled) {
        kinds = Self.kinds(of: "dose", in: catalogue)
        activities = Self.kinds(of: "activity", in: catalogue)
        let records: Set = ["dose", "food", "carbohydrate", "glucose", "activity"]
        commands = Set(
            catalogue.requests.filter { !records.contains($0.request) }.flatMap(\.examples)
                .compactMap { SpokenWords.plain($0.say).first }
        )
    }

    private static func kinds<Value: RawRepresentable<String> & Sendable>(
        of request: String, in catalogue: RequestCatalogue
    ) -> [Kind<Value>] {
        let value = catalogue.described(request)?.values.first { $0.name == "kind" }
        return (value?.options ?? [:]).compactMap { name, phrases in
            Value(rawValue: name).map {
                Kind(
                    value: $0, phrases: phrases.map(SpokenWords.plain),
                    misheard: (value?.heardAs?[name] ?? []).map(SpokenWords.plain)
                )
            }
        }
    }

    public func parse(_ text: String) -> [Parsed] {
        // Numbers and times are read before the text is cut, so `four and a half units` and `an hour
        // and ten minutes ago` stay whole.
        let words = SpokenTime.foldTimes(SpokenWords.read(text))
        let sentence = Sentence(text: text, words: words)
        var parts = words.indices.split { words[$0].isCut }.map { Part(sentence: sentence, range: $0.startIndex..<$0.endIndex) }

        // A part that says only when belongs to its neighbour: `4 units bolus, twenty minutes ago`.
        parts = merged(parts) { $0.isOnlyTime || $1.isOnlyTime }
        // So does one that says only the kind: `12 units, basal`.
        parts = merged(parts) { first, second in
            isOnlyKind(second) && isDoseWithoutKind(first) || isOnlyKind(first) && isDoseWithoutKind(second)
        }
        // And one that says only how much: `rice, 150 grams`, `a muffin and a half`.
        parts = merged(parts) { isFood($0) && isOnlyAmount($1) }

        var parsed: [Parsed] = [], foods: [Part] = []
        func closeFoods() {
            if let whole = foods.first.map({ $0.through(foods.last!) }) {
                var food = Parsed(request: request(whole), words: whole.words)
                if foods.count > 1 { food.parts = foods.map { single($0, of: whole) } }
                parsed.append(food)
            }
            foods = []
        }
        for part in parts {
            guard isFood(part) else {
                closeFoods()
                parsed.append(Parsed(request: request(part), words: part.words))
                continue
            }
            if startsNewFood(part, after: foods) { closeFoods() }
            foods.append(part)
        }
        closeFoods()
        return parsed
    }

    // MARK: Joining parts

    private func merged(_ parts: [Part], where belong: (Part, Part) -> Bool) -> [Part] {
        parts.reduce(into: []) { merged, part in
            if let last = merged.last, belong(last, part) {
                merged[merged.count - 1] = last.through(part)
            } else {
                merged.append(part)
            }
        }
    }

    private func isOnlyKind(_ part: Part) -> Bool {
        guard case .dose(nil, .some, _) = request(part) else { return false }
        return !part.said.contains { $0.number != nil || Self.unitWords.contains($0.text) }
    }

    private func isDoseWithoutKind(_ part: Part) -> Bool {
        if case .dose(_, nil, _) = request(part) { true } else { false }
    }

    private func isFood(_ part: Part) -> Bool {
        if case .food = request(part) { true } else { false }
    }

    private func isOnlyAmount(_ part: Part) -> Bool {
        let (question, stated) = FoodPhrase.parse(part.phrase)
        return stated == nil && question.food.isEmpty && question.amount != nil && part.said.contains { $0.number == nil }
    }

    /// `fish and chips` is one phrase. `two muffins and a banana` is two foods: joined, the banana
    /// would be counted twice. A time or a place closes the food it was said of.
    private func startsNewFood(_ part: Part, after foods: [Part]) -> Bool {
        guard let last = foods.last else { return false }
        if case .food(_, let place, let time) = request(last), place != nil || time != nil { return true }
        if FoodPhrase.parse(part.phrase).question.amount != nil { return true }
        let isCounted = foods.contains { FoodPhrase.parse($0.phrase).question.amount != nil }
        return isCounted && part.said.first.map { FoodPhrase.articles.contains($0.text) } ?? false
    }

    /// One food of a joined phrase, with the time and place said for them all.
    private func single(_ part: Part, of whole: Part) -> Parsed {
        guard case .food(let phrase, _, _) = request(part), case .food(_, let place, let time) = request(whole) else {
            return Parsed(request: request(part), words: part.words)
        }
        return Parsed(request: .food(phrase: phrase, place: place, time: time), words: part.words)
    }

    // MARK: Reading a part

    private static let unitWords: Set = ["unit", "units"]
    private static let glucoseWords = [["glucose"], ["blood", "sugar"], ["reading"], ["mmol"], ["millimoles"]]
    /// What makes `glucose` a thing eaten: `three glucose tablets`.
    private static let glucoseFoods: Set = [
        "tablet", "tablets", "tab", "tabs", "sweet", "sweets", "gel", "gels", "drink", "drinks", "syrup", "shot", "shots",
        "powder",
    ]

    /// The first of the kinds of request the part fits; nil where it is none.
    private func request(_ part: Part) -> SpokenRequest? {
        let said = part.said
        guard let first = said.first, !commands.contains(first.text) else { return nil }
        return dose(said, time: part.time) ?? glucose(said, time: part.time) ?? activity(said, time: part.time) ?? food(part)
    }

    /// The part's one number; nil where there are none, or several to choose from.
    private func onlyNumber(_ said: [SpokenWord]) -> Double? {
        let numbers = said.compactMap(\.number)
        return numbers.count == 1 ? numbers[0] : nil
    }

    private func dose(_ said: [SpokenWord], time: String?) -> SpokenRequest? {
        let isMeasured = said.indices.contains { index in
            Self.unitWords.contains(said[index].text) || said[index].text == "u" && index > 0 && said[index - 1].number != nil
        }
        // `two units of alcohol` is a drink.
        if isMeasured, said.contains(where: { $0.text == "alcohol" }) { return nil }

        let named = kinds.filter { kind in
            kind.phrases.contains { SpokenWords.contain(said, $0) }
                || kind.misheard.contains { isMeasured && SpokenWords.contain(said, $0) || isBesideNumber($0, in: said) }
        }
        guard isMeasured || !named.isEmpty else { return nil }
        let units = onlyNumber(said).flatMap { Int(exactly: $0) }.flatMap { HandEntry.units ~= $0 ? $0 : nil }
        return .dose(units: units, kind: named.count == 1 ? named[0].value : nil, time: time)
    }

    /// `bose 5`, `5 bose`: a misheard word is often a word of its own, so it needs a number at its side.
    private func isBesideNumber(_ phrase: [String], in said: [SpokenWord]) -> Bool {
        said.indices.contains { index in
            guard SpokenWords.starts(said, at: index, with: phrase) else { return false }
            let next = index + phrase.count
            return index > 0 && said[index - 1].number != nil || next < said.count && said[next].number != nil
        }
    }

    private func glucose(_ said: [SpokenWord], time: String?) -> SpokenRequest? {
        guard Self.glucoseWords.contains(where: { SpokenWords.contain(said, $0) }),
              !said.contains(where: { Self.glucoseFoods.contains($0.text) || FoodPhrase.gramsIn[$0.text] != nil })
        else { return nil }
        return .glucose(value: onlyNumber(said).flatMap(VoiceResolver.reading), time: time)
    }

    private func activity(_ said: [SpokenWord], time: String?) -> SpokenRequest? {
        let named = activities.filter { $0.phrases.contains { SpokenWords.contain(said, $0) } }
        guard !named.isEmpty else { return nil }
        let lengths = said.compactMap(\.minutes)
        let minutes = lengths.count == 1 ? Int(exactly: lengths[0].rounded()) : nil
        return .activity(
            kind: named.count == 1 ? named[0].value : nil,
            minutes: minutes.flatMap { HandEntry.minutes ~= $0 ? $0 : nil }, time: time
        )
    }

    private func food(_ part: Part) -> SpokenRequest? {
        let (phrase, place) = part.phraseAndPlace
        for words in [phrase, part.phrase] {
            let (question, stated) = FoodPhrase.parse(words)
            guard let stated else { continue }
            return .carbohydrate(
                grams: HandEntry.carbs ~= stated ? stated : nil, name: question.food.isEmpty ? nil : question.food,
                time: part.time
            )
        }
        // A number alone, or an article alone, is no food. An amount alone is, for the food before it.
        let (question, _) = FoodPhrase.parse(phrase)
        guard !question.food.isEmpty || part.said.contains(where: { $0.number == nil && !FoodPhrase.articles.contains($0.text) })
        else { return nil }
        return .food(phrase: phrase, place: place, time: part.time)
    }
}

// MARK: - Parts of a sentence

private struct Sentence {
    var text: String
    var words: [SpokenWord]
}

/// A run of a sentence's words that is one record.
private struct Part {
    var sentence: Sentence
    var range: Range<Int>

    private static let fillers: Set = [
        "add", "record", "log", "note", "please", "i", "i've", "i'm", "we", "we've", "have", "had", "having", "took", "taken",
        "taking", "ate", "eaten", "eating", "drank", "drinking", "just", "also", "um", "uh", "and", "then",
    ]
    private static let endings: Set = ["please", "too", "thanks", "just", "and", "then"]

    func through(_ last: Part) -> Part {
        Part(sentence: sentence, range: range.lowerBound..<last.range.upperBound)
    }

    var words: String { slice(range) }

    /// The words that say what the record is: no time, and nothing said around it.
    private var kept: [Int] {
        var kept = range.filter { !sentence.words[$0].isTime }
        while let last = kept.last, sentence.words[last].isMark || Self.endings.contains(sentence.words[last].text) { kept.removeLast() }
        while let first = kept.first, sentence.words[first].isMark || Self.fillers.contains(sentence.words[first].text) { kept.removeFirst() }
        return kept
    }

    var said: [SpokenWord] { kept.map { sentence.words[$0] }.filter { !$0.isMark } }

    var time: String? {
        let times = range.filter { sentence.words[$0].isTime }.map { slice($0..<$0 + 1) }
        return times.isEmpty ? nil : times.joined(separator: " ")
    }

    var isOnlyTime: Bool { time != nil && said.isEmpty }

    var phrase: String { phrase(kept[...]) }

    /// `a tuna sandwich from the canteen` as the food and the place.
    var phraseAndPlace: (String, String?) {
        let kept = kept
        let split = kept.indices.dropFirst().dropLast().first { ["from", "at"].contains(sentence.words[kept[$0]].text) }
        guard let split else { return (phrase, nil) }
        return (phrase(kept[..<split]), phrase(kept[(split + 1)...]))
    }

    /// The user's own text of these words, less any time between them.
    private func phrase(_ indices: ArraySlice<Int>) -> String {
        var runs: [Range<Int>] = []
        for index in indices {
            if let last = runs.last, last.upperBound == index {
                runs[runs.count - 1] = last.lowerBound..<index + 1
            } else {
                runs.append(index..<index + 1)
            }
        }
        return runs.map(slice).joined(separator: " ")
    }

    private func slice(_ range: Range<Int>) -> String {
        let words = sentence.words[range]
        return String(sentence.text[words.first!.range.lowerBound..<words.last!.range.upperBound])
    }
}

// MARK: - Times

public enum SpokenTime {
    /// `now`, `twenty minutes ago`, `20 min ago`, `an hour ago`, `half an hour ago`, `at 14:05`, `at 2 pm`, `at half one`,
    /// and an ISO 8601 date and time, which Siri may give in place of the words. A clock time is today's, so one
    /// later than now is returned as later and refused by the resolver. An hour said without its half of the day
    /// (`half one`) is the last one that has passed today. Nil where the words are none of these.
    public static func parse(_ words: String, now: Date, zone: TimeZone) -> Date? {
        if let date = iso(words.trimmingCharacters(in: .whitespacesAndNewlines), zone: zone) { return date }

        var said = foldLengths(SpokenWords.read(words)).filter { !$0.isMark }
        while let first = said.first, approximately.contains(first.text) { said.removeFirst() }
        if said.count > 1, said.last?.text == "today" { said.removeLast() }

        if ["now", "right now", "just now"].contains(said.map(\.text).joined(separator: " ")) { return now }
        if said.count == 2, let minutes = said[0].minutes, said[1].text == "ago" {
            return now.addingTimeInterval(-minutes * 60)
        }
        if said.first?.text == "at" { said.removeFirst() }
        guard let (clock, end) = Clock.read(said, at: 0), end == said.count else { return nil }
        return clock.date(now: now, zone: zone)
    }

    private static func iso(_ text: String, zone: TimeZone) -> Date? {
        guard text.contains(/^[0-9]{4}-[0-9]{2}-[0-9]{2}T/) else { return nil }
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains(".")).parse(text) { return date }
        // The zone's own time, with or without seconds.
        guard let match = text.wholeMatch(of: /([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2})(:[0-9]{2})?(?:\.[0-9]+)?/) else { return nil }
        let local = Date.ISO8601FormatStyle(timeZone: zone).year().month().day().time(includingFractionalSeconds: false)
        return try? local.parse("\(match.1)\(match.2 ?? ":00")")
    }

    // MARK: Finding a time in a sentence

    private static let approximately: Set = ["about", "around", "roughly", "nearly", "almost", "over", "just"]

    /// Words that say when and give no time. They are kept as the time, so that it is asked for and
    /// the record is not put at the present instead (Q15).
    private static let vague = [
        "yesterday", "last night", "this morning", "this afternoon", "this evening", "earlier", "today", "tonight",
        "at breakfast", "at breakfast time", "at lunch", "at lunchtime", "at dinner", "at dinnertime", "at teatime", "at bedtime",
    ].map(SpokenWords.plain).sorted { $0.count > $1.count }

    /// What can stand before `ago` where no length can be read: `a few minutes ago`, `two or three hours ago`.
    private static let beforeAgo: Set = [
        "a", "an", "and", "or", "to", "few", "couple", "of", "little", "while", "bit", "long", "some", "time", "moment", "moments",
        "minute", "minutes", "min", "mins", "hour", "hours", "day", "days", "week", "weeks", "about", "around",
    ]

    /// The words with each time as one, marked. Lengths of time are read as well.
    static func foldTimes(_ words: [SpokenWord]) -> [SpokenWord] {
        let words = foldLengths(words)
        var folded: [SpokenWord] = [], index = 0
        /// Puts the words from `start` of what is folded, and those up to `end`, together as a time.
        func take(from start: Int, to end: Int) {
            let time = SpokenWords.join(folded[start...] + words[index..<end]) { $0.isTime = true }
            folded.replaceSubrange(start..., with: [time])
            index = end
        }
        /// The start of the time, with `about` before it.
        func start() -> Int {
            var start = folded.count
            while start > 0, approximately.contains(folded[start - 1].text) { start -= 1 }
            return start
        }

        while index < words.count {
            if words[index].text == "ago" {
                take(from: startOfAgo(folded), to: index + 1)
            } else if words[index].text == "now" {
                let isRight = folded.last?.text == "right"
                take(from: isRight ? folded.count - 1 : start(), to: index + 1)
            } else if let phrase = vague.first(where: { SpokenWords.starts(words, at: index, with: $0) }) {
                take(from: start(), to: index + phrase.count)
            } else if let end = clock(in: words, at: index) {
                take(from: start(), to: end)
            } else {
                folded.append(words[index])
                index += 1
            }
        }
        return folded
    }

    private static func startOfAgo(_ folded: [SpokenWord]) -> Int {
        func isBeforeAgo(_ word: SpokenWord) -> Bool { beforeAgo.contains(word.text) || word.number != nil || word.minutes != nil }
        if folded.last?.minutes != nil {
            var start = folded.count - 1
            while start > 0, approximately.contains(folded[start - 1].text) { start -= 1 }
            // `a day and 2 hours ago`, `10 or 15 minutes ago`: the length is not the whole of it.
            let isPart = start > 1 && ["and", "or", "to"].contains(folded[start - 1].text) && isBeforeAgo(folded[start - 2])
            if !isPart { return start }
        }
        var start = folded.count
        while start > 0, isBeforeAgo(folded[start - 1]) { start -= 1 }
        return start
    }

    /// The end of a clock time that starts at `index`: after `at`, or plain from its form (`2 pm`, `14:05`).
    private static func clock(in words: [SpokenWord], at index: Int) -> Int? {
        let isAt = words[index].text == "at"
        let first = isAt ? index + 1 : index
        guard let (clock, end) = Clock.read(words, at: first), isAt || clock.isPlain else { return nil }
        // `at 4 units`, `at 40 grams` are amounts.
        if end < words.count, Clock.isMeasure(words[end].text) { return nil }
        return end
    }

    // MARK: Lengths

    private static let minuteWords: Set = ["minute", "minutes", "min", "mins"]
    private static let hourWords: Set = ["hour", "hours", "hr", "hrs", "h"]

    /// Each length of time as one word: `an hour and ten minutes`.
    static func foldLengths(_ words: [SpokenWord]) -> [SpokenWord] {
        var folded: [SpokenWord] = [], index = 0
        while index < words.count {
            guard let (minutes, end) = length(words, at: index) else {
                folded.append(words[index])
                index += 1
                continue
            }
            folded.append(SpokenWords.join(words[index..<end]) { $0.minutes = minutes })
            index = end
        }
        return folded
    }

    private static func length(_ words: [SpokenWord], at index: Int) -> (Double, Int)? {
        func has(_ phrase: [String], _ index: Int) -> Bool { index < words.count && SpokenWords.starts(words, at: index, with: phrase) }
        guard let (count, unit) = quantity(words, at: index), unit < words.count else { return nil }
        if minuteWords.contains(words[unit].text) { return (count, unit + 1) }
        guard hourWords.contains(words[unit].text) else { return nil }
        var minutes = count * 60, end = unit + 1
        for (part, more) in [(["and", "a", "half"], 30.0), (["and", "a", "quarter"], 15)] where has(part, end) {
            return (minutes + more, end + 3)
        }
        let next = has(["and"], end) ? end + 1 : end
        if let (more, unit) = quantity(words, at: next), unit < words.count, minuteWords.contains(words[unit].text) {
            minutes += more
            end = unit + 1
        }
        return (minutes, end)
    }

    private static func quantity(_ words: [SpokenWord], at index: Int) -> (Double, Int)? {
        guard index < words.count else { return nil }
        for (phrase, value) in [
            ("half an", 0.5), ("half a", 0.5), ("a quarter of an", 0.25), ("quarter of an", 0.25), ("a couple of", 2), ("a", 1), ("an", 1),
        ] {
            let phrase = SpokenWords.plain(phrase)
            if SpokenWords.starts(words, at: index, with: phrase) { return (value, index + phrase.count) }
        }
        guard let number = words[index].number, number.isFinite else { return nil }
        if number == 3, SpokenWords.starts(words, at: index + 1, with: ["quarters", "of", "an"]) { return (0.75, index + 4) }
        return (number, index + 1)
    }
}

/// A time of day as it was said.
private struct Clock {
    /// From midnight, or from midnight or midday where `isHalfKnown` is false.
    var minutes: Int
    /// Whether the half of the day is known: `2 pm`, `14:05`.
    var isHalfKnown: Bool
    /// Whether it is a time by its form alone, with no `at` before it.
    var isPlain: Bool

    static func isMeasure(_ word: String) -> Bool {
        ["unit", "units", "u", "ml", "mmol", "carbs"].contains(word) || FoodPhrase.gramsIn[word] != nil
    }

    func date(now: Date, zone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        func today(_ minutes: Int) -> Date? {
            calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: now)
        }
        guard !isHalfKnown else { return today(minutes) }
        let halves = [minutes % 720, minutes % 720 + 720].compactMap(today)
        return halves.last { $0 <= now } ?? halves.first
    }

    /// The clock time that starts at `index`, and the index after it.
    static func read(_ words: [SpokenWord], at index: Int) -> (Clock, Int)? {
        func text(_ index: Int) -> String? { index < words.count ? words[index].text : nil }
        func whole(_ index: Int, in range: ClosedRange<Int>) -> Int? {
            guard index < words.count, let number = words[index].number.flatMap({ Int(exactly: $0) }), range ~= number else { return nil }
            return number
        }

        switch text(index) {
        case "noon", "midday": return (Clock(minutes: 720, isHalfKnown: true, isPlain: false), index + 1)
        case "midnight": return (Clock(minutes: 0, isHalfKnown: true, isPlain: false), index + 1)
        default: break
        }

        var hour: Int, minute = 0, end: Int, isPlain = false, isHalfKnown = false
        if let digits = text(index)?.wholeMatch(of: /([0-9]{1,2})([:.])([0-9]{2})/), let h = Int(digits.1), let m = Int(digits.3), h < 24, m < 60 {
            (hour, minute, end) = (h, m, index + 1)
            isPlain = digits.2 == ":"
            // `08:05` is the 24-hour clock.
            isHalfKnown = digits.1.hasPrefix("0")
        } else if text(index) == "half" {
            let next = text(index + 1) == "past" ? index + 2 : index + 1
            guard let h = whole(next, in: 1...12) else { return nil }
            (hour, minute, end) = (h, 30, next + 1)
        } else if let (part, next) = beforeOrAfter(words, at: index), let h = whole(next, in: 1...12) {
            (hour, minute, end) = (h, part, next + 1)
        } else if let h = whole(index, in: 0...23) {
            (hour, end) = (h, index + 1)
            if let m = whole(end, in: 10...59), !(text(end + 1).map(isMeasure) ?? false) {
                (minute, end) = (m, end + 1)
            } else if ["oh", "o"].contains(text(end)), let m = whole(end + 1, in: 1...9) {
                (minute, end) = (m, end + 2)
            } else if ["o'clock", "oclock"].contains(text(end)) {
                end += 1
            }
        } else {
            return nil
        }

        for (phrase, isAfternoon) in halves where end < words.count && SpokenWords.starts(words, at: end, with: phrase) {
            end += phrase.count
            isPlain = true
            guard hour <= 12 else { break }
            isHalfKnown = true
            hour = hour % 12 + (isAfternoon ? 12 : 0)
            break
        }
        let isKnown = isHalfKnown || hour == 0 || hour > 12
        let minutes = (hour * 60 + minute + 1440) % 1440
        return (Clock(minutes: minutes, isHalfKnown: isKnown, isPlain: isPlain), end)
    }

    private static let halves = [
        ("am", false), ("pm", true), ("in the morning", false), ("this morning", false), ("in the afternoon", true),
        ("this afternoon", true), ("in the evening", true), ("this evening", true), ("at night", true),
    ].map { (SpokenWords.plain($0.0), $0.1) }

    /// `quarter past`, `ten to`, as minutes after the hour or, below 0, before it.
    private static func beforeOrAfter(_ words: [SpokenWord], at index: Int) -> (Int, Int)? {
        func text(_ index: Int) -> String? { index < words.count ? words[index].text : nil }
        var minutes: Int, end: Int
        if text(index) == "quarter" {
            (minutes, end) = (15, index + 1)
        } else if text(index) == "a", text(index + 1) == "quarter" {
            (minutes, end) = (15, index + 2)
        } else if let number = words[safe: index].flatMap({ $0.minutes ?? $0.number }).flatMap({ Int(exactly: $0) }), 1...59 ~= number {
            (minutes, end) = (number, index + 1)
        } else {
            return nil
        }
        switch text(end) {
        case "past": break
        case "to": minutes = -minutes
        default: return nil
        }
        return (minutes, end + 1)
    }
}

extension Array {
    fileprivate subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: - Foods

public enum FoodPhrase {
    static let articles: Set = ["a", "an", "the", "some", "my"]
    /// The words for a weight, with the grams in one.
    static let gramsIn: [String: Double] = [
        "g": 1, "gram": 1, "grams": 1, "gramme": 1, "grammes": 1, "kg": 1000, "kilo": 1000, "kilos": 1000, "kilogram": 1000,
        "kilograms": 1000,
    ]
    private static let volumes = [
        "ml": "ml", "mls": "ml", "millilitre": "ml", "millilitres": "ml", "milliliter": "ml", "milliliters": "ml", "cl": "cl",
        "l": "litre", "litre": "litre", "litres": "litre", "liter": "litre", "liters": "litre", "pint": "pint",
    ]
    private static let carbohydrateWords: Set = ["carb", "carbs", "carbohydrate", "carbohydrates"]
    /// Words that mean the food's own usual serving.
    private static let servings: Set = ["portion", "serving", "helping"]

    /// A food in the user's words as what to look up. `statedCarbohydrate` is set where the words give
    /// the carbohydrate themselves (`40 grams of carbs`); it is 0, which no record takes, where the
    /// figure they give is no whole number or is for each of several.
    ///
    /// The amount is nil where none was said (`a muffin`) and where what was said is not clear.
    /// The food is empty where the words are an amount alone.
    public static func parse(_ phrase: String) -> (question: FoodQuestion, statedCarbohydrate: Int?) {
        let words = trimmed(SpokenWords.read(phrase)[...])
        if let (grams, name) = stated(words, in: phrase) { return (FoodQuestion(food: name), grams) }

        let (amount, start) = leading(words)
        let (last, end) = trailing(words[start...], after: amount)
        let food = text(trimmed(words[start..<end]), in: phrase)
        return (FoodQuestion(food: food, amount: last ?? amount), nil)
    }

    // MARK: Stated carbohydrate

    private static func stated(_ words: ArraySlice<SpokenWord>, in phrase: String) -> (Int, String)? {
        for index in words.indices where carbohydrateWords.contains(words[index].text) {
            var before = index - 1
            func isBefore(_ matches: (SpokenWord) -> Bool) -> Bool { before >= words.startIndex && matches(words[before]) }
            if isBefore({ $0.text == "of" }) { before -= 1 }
            if isBefore({ gramsIn[$0.text] == 1 }) { before -= 1 }
            guard isBefore({ $0.number != nil }), let number = words[before].number else { continue }

            let isShared = words.contains { ["each", "per", "every"].contains($0.text) }
            let name = [trimmed(words[..<before]), trimmed(words[(index + 1)...])]
                .map { text(withoutLinks($0), in: phrase) }.filter { !$0.isEmpty }.joined(separator: " ")
            return (isShared ? 0 : Int(exactly: number) ?? 0, name)
        }
        return nil
    }

    private static func withoutLinks(_ words: ArraySlice<SpokenWord>) -> ArraySlice<SpokenWord> {
        let links: Set = ["with", "of", "for", "from", "in", "at", "as", "about", "containing", "has", "is", "a", "an", "the"]
        var words = words
        while let first = words.first, links.contains(first.text) { words.removeFirst() }
        while let last = words.last, links.contains(last.text) { words.removeLast() }
        return words
    }

    // MARK: Amounts

    /// The amount the words begin with, and where the food starts.
    private static func leading(_ words: ArraySlice<SpokenWord>) -> (FoodAmount?, Int) {
        func text(_ index: Int) -> String? { index < words.endIndex ? words[index].text : nil }
        func skippingOf(_ index: Int) -> Int { text(index) == "of" ? index + 1 : index }

        var index = words.startIndex
        let hasArticle = text(index).map(articles.contains) ?? false
        if hasArticle { index += 1 }

        // How many, and whether it was said: `a` before a serving is one.
        var count: Double?
        if index < words.endIndex, let number = words[index].number {
            index += 1
            if index < words.endIndex, words[index].number != nil {
                // `one fifty grams of rice`: two numbers are no amount.
                index += 1
                if text(index).map({ gramsIn[$0] != nil }) ?? false { index += 1 }
                return (nil, skippingOf(index))
            }
            count = number
            if ["quarters", "thirds"].contains(text(index)), text(index + 1) == "of" {
                count = number / (text(index) == "quarters" ? 4 : 3)
                index = afterPart(index + 1, text)
            }
        } else if text(index) == "half", text(index + 1) != "fat" {
            (count, index) = (0.5, afterPart(index + 1, text))
        } else if let part = ["quarter": 1.0 / 4, "third": 1.0 / 3][text(index) ?? ""], text(index + 1) == "of" {
            (count, index) = (part, afterPart(index + 1, text))
        } else if text(index) == "couple", text(index + 1) == "of" {
            (count, index) = (2, index + 2)
        }
        if text(index) == "dozen", count != nil || hasArticle {
            (count, index) = ((count ?? 1) * 12, index + 1)
        }
        // An amount of nothing, or one that cannot be read, is none.
        if let said = count, !(said > 0 && said.isFinite) {
            return (nil, text(index).map({ gramsIn[$0] != nil }) ?? false ? skippingOf(index + 1) : index)
        }

        guard count != nil || hasArticle, let unit = text(index) else { return (count.map { .count($0, of: nil) }, index) }
        let servingsSaid = count ?? 1
        if let grams = gramsIn[unit] { return (.grams(servingsSaid * grams), skippingOf(index + 1)) }
        let isOf = text(index + 1) == "of" && index + 2 < words.endIndex
        if let volume = volumes[singular(unit)] ?? volumes[unit], volume != "pint" || isOf {
            return (.count(servingsSaid, of: volume), skippingOf(index + 1))
        }
        if isOf {
            let unit = singular(unit)
            return (.count(servingsSaid, of: servings.contains(unit) ? nil : unit), index + 2)
        }
        return (count.map { .count($0, of: nil) }, index)
    }

    /// Past `of a` in `a quarter of a pizza`, `half the pizza`.
    private static func afterPart(_ index: Int, _ text: (Int) -> String?) -> Int {
        var index = index
        if text(index) == "of" { index += 1 }
        if text(index).map(articles.contains) ?? false { index += 1 }
        return index
    }

    /// An amount after the food: `rice, 150 grams`, `a muffin and a half`. Gives where the food ends.
    private static func trailing(_ words: ArraySlice<SpokenWord>, after amount: FoodAmount?) -> (FoodAmount?, Int) {
        let end = words.endIndex
        if words.count > 2, let grams = gramsIn[words[end - 1].text], let number = words[end - 2].number, number > 0, number.isFinite {
            return (.grams(number * grams), end - 2)
        }
        if words.count > 3, words.suffix(3).map(\.text) == ["and", "a", "half"] {
            switch amount {
            case nil: return (.count(1.5, of: nil), end - 3)
            case .count(let count, let unit): return (.count(count + 0.5, of: unit), end - 3)
            case .grams: break
            }
        }
        return (nil, end)
    }

    // MARK: Words

    private static func trimmed(_ words: ArraySlice<SpokenWord>) -> ArraySlice<SpokenWord> {
        var words = words
        while words.first?.isMark ?? false { words.removeFirst() }
        while words.last?.isMark ?? false { words.removeLast() }
        return words
    }

    private static func text(_ words: ArraySlice<SpokenWord>, in phrase: String) -> String {
        guard let first = words.first, let last = words.last else { return "" }
        return String(phrase[first.range.lowerBound..<last.range.upperBound])
    }

    /// `slices` is `slice`, `glasses` is `glass`, by the endings of English plurals.
    private static func singular(_ word: String) -> String {
        guard word.count >= 4, word.hasSuffix("s"), !word.hasSuffix("ss") else { return word }
        if word.hasSuffix("ies") { return word.dropLast(3) + "y" }
        return String(word.dropLast(["sses", "xes", "ches", "shes"].contains(where: word.hasSuffix) ? 2 : 1))
    }
}
