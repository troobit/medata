import Foundation
import Records
import Testing
import Voice

struct SentenceParserTests {
    private let parser = SentenceParser()

    private func requests(_ text: String) -> [SpokenRequest?] { parser.parse(text).map(\.request) }

    // MARK: The description's examples

    struct Case: Sendable, CustomTestStringConvertible {
        var request: String
        var example: RequestCatalogue.Example
        var testDescription: String { example.say }
    }

    static let cases = RequestCatalogue.bundled.requests.flatMap { described in
        described.examples.map { Case(request: described.request, example: $0) }
    }

    @Test(arguments: cases) func readsEveryExample(_ given: Case) throws {
        let parsed = parser.parse(given.example.say)
        guard ["dose", "food", "carbohydrate", "glucose", "activity"].contains(given.request) else {
            // Undo, a quick add and the launchers are said to an assistant; the sheet takes no order.
            #expect(parsed == [.init(request: nil, words: given.example.say)])
            return
        }
        let expected = [(given.request, given.example.expect)] + (given.example.also ?? []).map { ($0.request, $0.expect) }
        try #require(parsed.count == expected.count)
        for (parsed, (name, expect)) in zip(parsed, expected) {
            let (request, values) = Self.values(of: try #require(parsed.request))
            #expect(request == name)
            #expect(values == expect)
        }
    }

    /// The request as the file writes one: its name and the values said, a time in minutes from now.
    private static func values(of request: SpokenRequest) -> (String, [String: Detail.Value]) {
        func text(_ text: String?) -> Detail.Value? { text.map { .string($0) } }
        func number(_ number: Int?) -> Detail.Value? { number.map { .number(Double($0)) } }
        func minutes(_ time: String?) -> Detail.Value? {
            time.map { said in
                guard let date = SpokenTime.parse(said, now: Clock.now, zone: Clock.zone) else { return .string("not read: \(said)") }
                return .string("\(Int(date.timeIntervalSince(Clock.now) / 60)) min")
            }
        }
        let (name, values): (String, [String: Detail.Value?]) = switch request {
        case .dose(let units, let kind, let time):
            ("dose", ["units": number(units), "kind": text(kind?.rawValue), "time": minutes(time)])
        case .food(let phrase, let place, let time):
            ("food", ["food": text(phrase), "place": text(place), "time": minutes(time)])
        case .carbohydrate(let grams, let name, let time):
            ("carbohydrate", ["grams": number(grams), "name": text(name), "time": minutes(time)])
        case .glucose(let value, let time):
            ("glucose", ["value": value.map { .number($0) }, "time": minutes(time)])
        case .activity(let kind, let minutesLong, let time):
            ("activity", ["kind": text(kind?.rawValue), "minutes": number(minutesLong), "time": minutes(time)])
        }
        return (name, values.compactMapValues { $0 })
    }

    // MARK: Doses

    @Test(arguments: [
        ("4 units bolus", 4, InsulinKind.bolus), ("Add 4 units, bolus.", 4, .bolus), ("4u bolus", 4, .bolus), ("4 units of bose", 4, .bolus),
        ("bolas 5", 5, .bolus), ("bose 5", 5, .bolus), ("twenty four units basal", 24, .basal), ("twenty-four units of basal", 24, .basal),
        ("12 units basil", 12, .basal), ("12 units of long-acting", 12, .basal), ("12 units of long acting insulin", 12, .basal),
        ("12 units background", 12, .basal), ("12 units, basal", 12, .basal), ("basal, 12 units", 12, .basal),
        ("sixty units basal", 60, .basal), ("one unit bolus", 1, .bolus),
    ]) func readsADose(words: String, units: Int, kind: InsulinKind) {
        #expect(requests(words) == [.dose(units: units, kind: kind, time: nil)])
    }

    /// Units that are no single whole number from 1 to 60 are left to be asked for.
    @Test(arguments: [
        "four and a half units bolus", "4.5 units bolus", "4½ units bolus", "4 1/2 units bolus", "half a unit bolus", ".5 units bolus",
        "point five units bolus", "4,5 units bolus", "0 units bolus", "61 units bolus", "70 units bolus", "a hundred and four units bolus",
        "4 or 5 units bolus", "4-5 units bolus", "one two units bolus", "for units bolus", "bolus", "a hundred units bolus",
        "bolus 4 and a half",
    ]) func unclearUnitsAreNil(words: String) {
        #expect(requests(words) == [.dose(units: nil, kind: .bolus, time: nil)])
    }

    @Test(arguments: ["4 units", "4 units of insulin", "4 units bolus or basal"]) func anUnclearKindIsNil(words: String) {
        #expect(requests(words) == [.dose(units: 4, kind: nil, time: nil)])
    }

    @Test func severalDosesKeepTheirOwnKind() {
        #expect(requests("4 units bolus and 12 units basal") == [
            .dose(units: 4, kind: .bolus, time: nil), .dose(units: 12, kind: .basal, time: nil),
        ])
        #expect(requests("bolus, 4 units, basal, 12 units") == [
            .dose(units: 4, kind: .bolus, time: nil), .dose(units: 12, kind: .basal, time: nil),
        ])
    }

    /// The numbers of a time are never the units.
    @Test func aTimeIsNotTheUnits() {
        #expect(requests("bolus twenty minutes ago") == [.dose(units: nil, kind: .bolus, time: "twenty minutes ago")])
        #expect(requests("4 units bolus 20 minutes ago") == [.dose(units: 4, kind: .bolus, time: "20 minutes ago")])
        #expect(requests("4 units bolus, 20 minutes ago") == [.dose(units: 4, kind: .bolus, time: "20 minutes ago")])
        #expect(requests("an hour and 10 minutes ago I took 4 units bolus") == [.dose(units: 4, kind: .bolus, time: "an hour and 10 minutes ago")])
        #expect(requests("4 units bolus at 14:05") == [.dose(units: 4, kind: .bolus, time: "at 14:05")])
        #expect(requests("at 2 pm 4 units bolus") == [.dose(units: 4, kind: .bolus, time: "at 2 pm")])
        #expect(requests("at 2 12 units basal") == [.dose(units: 12, kind: .basal, time: "at 2")])
    }

    /// A time that cannot be read is kept, so that it is asked for (Q15).
    @Test(arguments: ["yesterday", "a few minutes ago", "this morning", "at lunchtime", "earlier", "two or three hours ago"])
    func aVagueTimeIsKept(time: String) {
        #expect(requests("4 units bolus \(time)") == [.dose(units: 4, kind: .bolus, time: time)])
        #expect(SpokenTime.parse(time, now: Clock.now, zone: Clock.zone) == nil)
    }

    @Test func aTimeAndADayAreOneTime() {
        #expect(requests("4 units bolus at 2 pm yesterday") == [.dose(units: 4, kind: .bolus, time: "at 2 pm yesterday")])
    }

    // MARK: The rest

    @Test(arguments: [
        ("my glucose is 6.4", 6.4), ("glucose 6.45", 6.5), ("6.4 mmol/L", 6.4), ("blood sugar was twelve", 12), ("glucose at 6.4", 6.4),
    ]) func readsGlucose(words: String, value: Double) {
        #expect(requests(words) == [.glucose(value: value, time: nil)])
    }

    @Test func glucoseOutOfRangeIsNil() {
        #expect(requests("glucose 120") == [.glucose(value: nil, time: nil)])
        #expect(requests("glucose 0.9") == [.glucose(value: nil, time: nil)])
    }

    /// Glucose that is eaten is no reading, and alcohol is no dose.
    @Test(arguments: ["three glucose tablets", "10 grams of glucose", "two units of alcohol", "pasta with basil"])
    func foodsThatSoundLikeAnotherRecord(words: String) {
        #expect(requests(words) == [.food(phrase: words, place: nil, time: nil)])
    }

    @Test func readsAnActivity() {
        #expect(requests("a 1 hour and 20 minute run") == [.activity(kind: .run, minutes: 80, time: nil)])
        #expect(requests("walked and swam") == [.activity(kind: .walk, minutes: nil, time: nil), .activity(kind: .swim, minutes: nil, time: nil)])
        #expect(requests("gym at 2 pm") == [.activity(kind: .gym, minutes: nil, time: "at 2 pm")])
    }

    @Test func readsStatedCarbohydrate() {
        #expect(requests("a muffin with 40 grams of carbs") == [.carbohydrate(grams: 40, name: "muffin", time: nil)])
        #expect(requests("1200 grams of carbs") == [.carbohydrate(grams: nil, name: nil, time: nil)])
        #expect(requests("40 grams of carbs at 2 pm") == [.carbohydrate(grams: 40, name: nil, time: "at 2 pm")])
    }

    @Test func takesThePlaceAndTimeFromAFood() {
        for words in ["a Muffin from Insomnia twenty minutes ago", "a Muffin twenty minutes ago from Insomnia"] {
            #expect(requests(words) == [.food(phrase: "a Muffin", place: "Insomnia", time: "twenty minutes ago")])
        }
    }

    // MARK: Several records

    @Test func cutsASentenceIntoItsRecords() {
        let parsed = parser.parse("Record a muffin, 4 units bolus and a 30 minute walk.")
        #expect(parsed == [
            .init(request: .food(phrase: "a muffin", place: nil, time: nil), words: "Record a muffin"),
            .init(request: .dose(units: 4, kind: .bolus, time: nil), words: "4 units bolus"),
            .init(request: .activity(kind: .walk, minutes: 30, time: nil), words: "a 30 minute walk"),
        ])
    }

    @Test func neighbouringFoodsAreOnePhraseWithItsParts() {
        let parsed = parser.parse("fish and chips from the van an hour ago")
        #expect(parsed.count == 1)
        #expect(parsed.first?.request == .food(phrase: "fish and chips", place: "the van", time: "an hour ago"))
        #expect(parsed.first?.parts == [
            .init(request: .food(phrase: "fish", place: "the van", time: "an hour ago"), words: "fish"),
            .init(request: .food(phrase: "chips", place: "the van", time: "an hour ago"), words: "chips from the van an hour ago"),
        ])
    }

    /// Joined, the second food would be counted as often as the first.
    @Test func aCountedFoodIsNotJoinedToAnother() {
        #expect(requests("two muffins and a banana") == [
            .food(phrase: "two muffins", place: nil, time: nil), .food(phrase: "a banana", place: nil, time: nil),
        ])
        #expect(requests("a muffin and two bananas") == [
            .food(phrase: "a muffin", place: nil, time: nil), .food(phrase: "two bananas", place: nil, time: nil),
        ])
    }

    @Test func anAmountAfterItsFoodStaysWithIt() {
        #expect(requests("rice, 150 grams") == [.food(phrase: "rice, 150 grams", place: nil, time: nil)])
        #expect(requests("a muffin and a half") == [.food(phrase: "a muffin and a half", place: nil, time: nil)])
    }

    @Test func wordsThatAreNoRequestComeBackAsWords() {
        #expect(parser.parse("undo that and 4 units bolus") == [
            .init(request: nil, words: "undo that"), .init(request: .dose(units: 4, kind: .bolus, time: nil), words: "4 units bolus"),
        ])
        #expect(parser.parse("the") == [.init(request: nil, words: "the")])
        #expect(parser.parse("4") == [.init(request: nil, words: "4")])
        #expect(parser.parse("").isEmpty)
        #expect(parser.parse(" ... ").isEmpty)
    }
}
