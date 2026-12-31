import FoodLookup
import Foundation
import Records
import Testing
import Voice

/// Dictated text read into requests (voice 6.2, 6.4, 6.5). The units, kind and grams read here are what the
/// entry sheet offers to save, so a number that was not said, or one outside its range, must never appear.
@Suite struct SentenceParserTests {
    private let parser = SentenceParser()

    private func requests(_ text: String) -> [SpokenRequest?] {
        parser.parse(text).map(\.request)
    }

    // MARK: The description's examples

    /// One sentence of `Requests.json` with the request it is an example of.
    struct Example: Sendable, CustomTestStringConvertible {
        let request: String
        let example: RequestCatalogue.Example
        var testDescription: String { example.say }
    }

    /// The five requests dictation reads. `undo`, `save quick add` and the launchers are not read from a sentence.
    static let examples = ["dose", "food", "carbohydrate", "glucose", "activity"].flatMap { name in
        (RequestCatalogue.bundled.described(name)?.examples ?? []).map { Example(request: name, example: $0) }
    }

    @Test func theFileHasExamplesOfEveryRequestRead() {
        #expect(Set(Self.examples.map(\.request)).count == 5)
        #expect(Self.examples.count >= 30)
    }

    @Test(arguments: examples)
    func everyExampleGivesItsRequestAndValues(_ item: Example) throws {
        let parsed = parser.parse(item.example.say)
        let expected = [(item.request, item.example.expect)] + (item.example.also ?? []).map { ($0.request, $0.expect) }
        try #require(parsed.count == expected.count, "\(parsed)")
        for (parsed, expected) in zip(parsed, expected) {
            check(parsed.request, is: expected.0, with: expected.1)
        }
    }

    private func number(_ value: Int?) -> Detail.Value? { value.map { .number(Double($0)) } }
    private func words(_ value: String?) -> Detail.Value? { value.map { .string($0) } }

    private func check(_ request: SpokenRequest?, is name: String, with expect: [String: Detail.Value]) {
        var read: [String: Detail.Value?] = [:]
        let time: String?
        switch (name, request) {
        case ("dose", .dose(let units, let kind, let said)):
            read = ["units": number(units), "kind": words(kind?.rawValue)]
            time = said
        case ("food", .food(let phrase, let place, let said)):
            let question = FoodPhrase.parse(phrase).question
            read = ["food": .string(question.food), "place": words(place)]
            switch question.amount {
            case .grams(let grams): read["grams"] = .number(grams)
            case .count(let count, let unit):
                read["count"] = .number(count)
                read["unit"] = words(unit)
            case nil: break
            }
            #expect(FoodPhrase.parse(phrase).statedCarbohydrate == nil)
            time = said
        case ("carbohydrate", .carbohydrate(let grams, let name, let said)):
            read = ["grams": number(grams), "name": words(name)]
            time = said
        case ("glucose", .glucose(let value, let said)):
            read = ["value": value.map { .number($0) }]
            time = said
        case ("activity", .activity(let kind, let minutes, let said)):
            read = ["kind": words(kind?.rawValue), "minutes": number(minutes)]
            time = said
        default:
            Issue.record("expected \(name), read \(String(describing: request))")
            return
        }
        var expect = expect
        let expectedTime = expect.removeValue(forKey: "time")
        #expect(read.compactMapValues(\.self) == expect)
        #expect(instant(time) == instant(expected: expectedTime), "time: \(time ?? "none")")
    }

    /// The instant the words of a request give, or nil where no time was said.
    private func instant(_ said: String?) -> Date?? {
        said.map { SpokenTime.parse($0, now: Clock.now, zone: Clock.zone) }
    }

    /// An example's time: `-20 min`, that long before now, or `14:05`, today's.
    private func instant(expected: Detail.Value?) -> Date?? {
        guard case .string(let text) = expected else { return nil }
        if let ago = text.wholeMatch(of: /-(\d+) min/), let minutes = Double(ago.1) {
            return Clock.ago(minutes: minutes)
        }
        if let clock = text.wholeMatch(of: /(\d\d):(\d\d)/), let hour = Int(clock.1), let minute = Int(clock.2) {
            return Clock.today(hour, minute)
        }
        Issue.record("an example's time is \(text)")
        return nil
    }

    // MARK: Doses

    @Test func readsADose() {
        #expect(requests("Add 4 units bolus.") == [.dose(units: 4, kind: .bolus, time: nil)])
        #expect(requests("four units of basal") == [.dose(units: 4, kind: .basal, time: nil)])
        #expect(requests("4u bolus") == [.dose(units: 4, kind: .bolus, time: nil)])
        #expect(requests("I took 12 units of long acting insulin") == [.dose(units: 12, kind: .basal, time: nil)])
        #expect(requests("twenty five units basal") == [.dose(units: 25, kind: .basal, time: nil)])
        #expect(requests("a correction of 2 units") == [.dose(units: 2, kind: .bolus, time: nil)])
    }

    @Test func aKindNotSaidIsNoKind() {
        #expect(requests("add 4 units") == [.dose(units: 4, kind: nil, time: nil)])
        #expect(requests("4 units of insulin") == [.dose(units: 4, kind: nil, time: nil)])
    }

    @Test func aMishearingOfBolusIsBolus() {
        #expect(requests("6 units bose") == [.dose(units: 6, kind: .bolus, time: nil)])
        #expect(requests("6 units bolas") == [.dose(units: 6, kind: .bolus, time: nil)])
        #expect(requests("bose 6") == [.dose(units: 6, kind: .bolus, time: nil)])
    }

    /// A fraction or a number outside 1 to 60 is never a dose's units (1.2).
    @Test(arguments: [
        "four and a half units", "4.5 units", "70 units", "0 units", "61 units", "a hundred and fifty units",
        "six point four units",
    ])
    func unitsThatAreNotWholeOrInRangeAreNoUnits(_ said: String) {
        #expect(requests(said) == [.dose(units: nil, kind: nil, time: nil)])
        #expect(requests(said + " bolus") == [.dose(units: nil, kind: .bolus, time: nil)])
    }

    @Test func theEndsOfTheUnitsRangeAreUnits() {
        #expect(requests("1 unit bolus") == [.dose(units: 1, kind: .bolus, time: nil)])
        #expect(requests("60 units basal") == [.dose(units: 60, kind: .basal, time: nil)])
    }

    /// Two numbers side by side are not joined into one, and neither is taken as the dose.
    @Test func twoNumbersTogetherAreNoDose() {
        for said in ["1 50 units bolus", "six four units bolus", "4 6 bolus", "twenty twelve units bolus", "one fifty units bolus"] {
            let read = requests(said)
            #expect(read.count == 1)
            if case .dose = read.first { Issue.record("\(said) read as a dose") }
        }
    }

    @Test func aDoseTakesItsTime() {
        #expect(requests("12 units basal twenty minutes ago") == [.dose(units: 12, kind: .basal, time: "20 minutes ago")])
        #expect(requests("4 units bolus at 2 pm") == [.dose(units: 4, kind: .bolus, time: "at 2 pm")])
        #expect(requests("4 units bolus now") == [.dose(units: 4, kind: .bolus, time: "now")])
    }

    /// Words the grammar does not read beside a dose leave it unread: nothing is offered as a dose at a time not said.
    @Test func aDoseWithWordsNotReadIsNoDose() {
        for said in ["4 units bolus yesterday", "4 units bolus for lunch", "2 units of alcohol"] {
            if case .dose = requests(said).first { Issue.record("\(said) read as a dose") }
        }
    }

    // MARK: Glucose, activity, carbohydrate

    @Test func readsAGlucoseReading() {
        #expect(requests("glucose 6.4") == [.glucose(value: 6.4, time: nil)])
        #expect(requests("my blood sugar is 5.8 mmol") == [.glucose(value: 5.8, time: nil)])
        #expect(requests("blood glucose 7") == [.glucose(value: 7, time: nil)])
        #expect(requests("glucose 45") == [.glucose(value: nil, time: nil)])
        #expect(requests("glucose 0.4") == [.glucose(value: nil, time: nil)])
        #expect(requests("glucose 30") == [.glucose(value: 30, time: nil)])
    }

    /// Glucose tablets are a food: a count of them is not a reading.
    @Test func aFoodNamingGlucoseIsAFood() {
        #expect(requests("3 glucose tablets") == [.food(phrase: "3 glucose tablets", place: nil, time: nil)])
        #expect(requests("2 sugars") == [.food(phrase: "2 sugars", place: nil, time: nil)])
    }

    @Test func readsAnActivity() {
        #expect(requests("a swim") == [.activity(kind: .swim, minutes: nil, time: nil)])
        #expect(requests("went for a 30 minute run") == [.activity(kind: .run, minutes: 30, time: nil)])
        #expect(requests("water polo for an hour") == [.activity(kind: .waterPolo, minutes: 60, time: nil)])
        #expect(requests("cycled for one and a half hours") == [.activity(kind: .cycle, minutes: 90, time: nil)])
        #expect(requests("walk 2000 minutes") == [.activity(kind: .walk, minutes: nil, time: nil)])
        #expect(requests("a run twenty minutes ago") == [.activity(kind: .run, minutes: nil, time: "20 minutes ago")])
    }

    /// A food holding an activity's word is a food.
    @Test func aFoodNamingAnActivityIsAFood() {
        #expect(requests("polo mints") == [.food(phrase: "polo mints", place: nil, time: nil)])
        #expect(requests("the other half of the pizza") == [.food(phrase: "the other half of the pizza", place: nil, time: nil)])
    }

    @Test func readsAStatedCarbohydrate() {
        #expect(requests("add 40 grams of carbs") == [.carbohydrate(grams: 40, name: nil, time: nil)])
        #expect(requests("40g of carbohydrate") == [.carbohydrate(grams: 40, name: nil, time: nil)])
        #expect(requests("1200 grams of carbs") == [.carbohydrate(grams: nil, name: nil, time: nil)])
        #expect(requests("1,200 grams of carbs") == [.carbohydrate(grams: nil, name: nil, time: nil)])
        #expect(requests("999 grams of carbs") == [.carbohydrate(grams: 999, name: nil, time: nil)])
        #expect(requests("forty and a half grams of carbs") == [.carbohydrate(grams: nil, name: nil, time: nil)])
        #expect(requests("15 grams of carbs ten minutes ago") == [.carbohydrate(grams: 15, name: nil, time: "10 minutes ago")])
    }

    // MARK: Food

    @Test func aFoodKeepsItsAmountInItsWords() {
        #expect(requests("record a muffin") == [.food(phrase: "a muffin", place: nil, time: nil)])
        #expect(requests("Two muffins") == [.food(phrase: "2 muffins", place: nil, time: nil)])
        #expect(requests("I had 150 grams of rice") == [.food(phrase: "150 grams of rice", place: nil, time: nil)])
    }

    @Test func aPlaceIsTakenFromAFood() {
        #expect(requests("a sausage roll from the bakery") == [.food(phrase: "a sausage roll", place: "the bakery", time: nil)])
        #expect(requests("a burger at five guys") == [.food(phrase: "a burger", place: "5 guys", time: nil)])
        #expect(
            requests("a coffee from the corner shop at 2 pm") == [.food(phrase: "a coffee", place: "the corner shop", time: "at 2 pm")]
        )
        #expect(requests("a banana an hour ago") == [.food(phrase: "a banana", place: nil, time: "an hour ago")])
    }

    // MARK: Several records

    @Test func oneSentenceHoldsSeveralRecords() {
        let parsed = parser.parse("a muffin and 4 units bolus")
        #expect(parsed.map(\.request) == [.food(phrase: "a muffin", place: nil, time: nil), .dose(units: 4, kind: .bolus, time: nil)])
        #expect(parsed.map(\.words) == ["a muffin", "4 units bolus"])

        #expect(
            requests("glucose 6.4, 4 units bolus then a banana") == [
                .glucose(value: 6.4, time: nil), .dose(units: 4, kind: .bolus, time: nil),
                .food(phrase: "a banana", place: nil, time: nil),
            ]
        )
        #expect(
            requests("4 units bolus and 12 units basal") == [
                .dose(units: 4, kind: .bolus, time: nil), .dose(units: 12, kind: .basal, time: nil),
            ]
        )
    }

    @Test func neighbouringFoodsAreOnePhrase() {
        let parsed = parser.parse("fish and chips")
        #expect(parsed.map(\.request) == [.food(phrase: "fish and chips", place: nil, time: nil)])
        #expect(parsed.map(\.words) == ["fish and chips"])

        #expect(
            requests("fish and chips from the chipper an hour ago and 6 units bolus") == [
                .food(phrase: "fish and chips", place: "the chipper", time: "an hour ago"),
                .dose(units: 6, kind: .bolus, time: nil),
            ]
        )
        // A food with its own time or place stands alone, as joining would lose it.
        #expect(
            requests("a muffin an hour ago and a banana") == [
                .food(phrase: "a muffin", place: nil, time: "an hour ago"), .food(phrase: "a banana", place: nil, time: nil),
            ]
        )
        // Only `and` joins.
        #expect(requests("fish, chips").count == 2)
    }

    // MARK: No request

    @Test func wordsThatAreNoRequestComeBackAsWords() {
        for said in ["record", "12", "twenty minutes ago"] {
            let parsed = parser.parse(said)
            #expect(parsed.count == 1, "\(said)")
            #expect(parsed.first?.request == nil, "\(said)")
        }
        #expect(parser.parse("12").first?.words == "12")
        #expect(parser.parse("4 units bolus and 12").map(\.request) == [.dose(units: 4, kind: .bolus, time: nil), nil])
        #expect(parser.parse("").isEmpty)
        #expect(parser.parse(" , and ").isEmpty)
    }

    /// The same words always give the same requests (decision Q12).
    @Test func readingIsRepeatable() {
        let said = "a muffin and 4 units bolus twenty minutes ago"
        #expect(parser.parse(said) == parser.parse(said))
    }
}
