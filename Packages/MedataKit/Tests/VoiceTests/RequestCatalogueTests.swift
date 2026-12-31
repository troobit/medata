import Foundation
import Records
import Testing
import Voice

/// The description of what can be said (voice 10.4), held to `HandEntry`'s ranges and to the
/// examples the parser's test and the script are built from (7.1).
@Suite struct RequestCatalogueTests {
    private let catalogue = RequestCatalogue.bundled

    private func value(_ request: String, _ name: String) throws -> RequestCatalogue.Value {
        try #require(catalogue.described(request)?.values.first { $0.name == name })
    }

    private func examples(_ request: String) -> [RequestCatalogue.Example] {
        catalogue.described(request)?.examples ?? []
    }

    private var allExamples: [(request: RequestCatalogue.Described, example: RequestCatalogue.Example)] {
        catalogue.requests.flatMap { request in request.examples.map { (request, $0) } }
    }

    private func bounds(_ range: ClosedRange<Int>, dividedBy divisor: Double = 1) -> [Double] {
        [Double(range.lowerBound) / divisor, Double(range.upperBound) / divisor]
    }

    // MARK: The requests and their values

    @Test func holdsEveryRequestOnce() {
        #expect(
            catalogue.requests.map(\.request) == [
                "dose", "food", "carbohydrate", "glucose", "activity", "undo", "save quick add", "capture", "log dose",
                "speak",
            ]
        )
        #expect(catalogue.described("dose")?.request == "dose")
        #expect(catalogue.described("pump") == nil)
    }

    @Test func valuesAreThoseOfTheDesign() {
        let names = Dictionary(uniqueKeysWithValues: catalogue.requests.map { ($0.request, $0.values.map(\.name)) })
        #expect(names["dose"] == ["units", "kind", "time"])
        #expect(names["food"] == ["food", "place", "time"])
        #expect(names["carbohydrate"] == ["grams", "name", "time"])
        #expect(names["glucose"] == ["value", "time"])
        #expect(names["activity"] == ["kind", "minutes", "time"])
        #expect(names["undo"] == [])
        #expect(names["save quick add"] == ["name"])
        #expect(names["capture"] == [])
        #expect(names["log dose"] == [])
        #expect(names["speak"] == [])

        let required = catalogue.requests.flatMap { request in
            request.values.filter(\.required).map { "\(request.request).\($0.name)" }
        }
        #expect(required == ["dose.units", "dose.kind", "food.food", "carbohydrate.grams", "glucose.value", "activity.kind"])
    }

    /// A range that differed from `HandEntry`'s would let Siri be told a dose the save refuses, or refuse one it takes.
    @Test func rangesAreHandEntrys() throws {
        #expect(try value("dose", "units").range == bounds(HandEntry.units))
        #expect(try value("carbohydrate", "grams").range == bounds(HandEntry.carbs))
        #expect(try value("glucose", "value").range == bounds(HandEntry.glucoseTenths, dividedBy: 10))
        #expect(try value("activity", "minutes").range == bounds(HandEntry.minutes))

        let ranged = catalogue.requests.flatMap { request in
            request.values.filter { $0.range != nil }.map { "\(request.request).\($0.name)" }
        }
        #expect(ranged == ["dose.units", "carbohydrate.grams", "glucose.value", "activity.minutes"])
    }

    @Test func kindsAreTheRecordsOwn() throws {
        let dose = try value("dose", "kind")
        #expect(Set(try #require(dose.options).keys) == Set(InsulinKind.allCases.map(\.rawValue)))
        #expect(dose.heardAs == ["bolus": ["bose", "bolas"]])

        let activity = try value("activity", "kind")
        #expect(Set(try #require(activity.options).keys) == Set(ActivityKind.allCases.map(\.rawValue)))
    }

    /// A word that meant two kinds would record a dose or an activity as the wrong one.
    @Test func noWordMeansTwoKinds() {
        for request in catalogue.requests {
            for value in request.values {
                let words = (value.options ?? [:]).merging(value.heardAs ?? [:]) { $0 + $1 }.values.flatMap(\.self)
                #expect(Set(words).count == words.count, "\(request.request).\(value.name)")
                #expect(words.allSatisfy { $0 == $0.lowercased() && !$0.isEmpty })
                // Each kind is among its own words, and a mishearing is of a kind there is.
                for (kind, said) in value.options ?? [:] { #expect(said.contains(kind)) }
                for kind in (value.heardAs ?? [:]).keys { #expect(value.options?[kind] != nil) }
            }
        }
    }

    @Test func everyValueHasItsQuestion() throws {
        for request in catalogue.requests {
            for value in request.values {
                #expect(value.ask.hasSuffix("?"), "\(request.request).\(value.name)")
            }
            #expect(!request.records.isEmpty)
        }
        #expect(try value("dose", "units").ask == "How many units?")
        #expect(try value("dose", "kind").ask == "Bolus or basal?")
        #expect(try value("carbohydrate", "grams").ask == "How many grams of carbohydrate?")
        #expect(try value("save quick add", "name").ask == "What should it be called?")
        for request in ["dose", "food", "carbohydrate", "glucose", "activity"] {
            #expect(try value(request, "time").ask == "When was it?")
        }
    }

    // MARK: The examples

    @Test func hasEnoughExamples() {
        for request in catalogue.requests {
            #expect(request.examples.count >= 3, "\(request.request)")
        }
        let said = allExamples.map(\.example.say)
        #expect(said.count >= 30)
        #expect(Set(said).count == said.count)
    }

    @Test func examplesAreWordedAsTheUserSpeaks() {
        let said = Set(allExamples.map(\.example.say))
        #expect(said.isSuperset(of: ["add 4 units bolus", "record a muffin", "add 40 grams of carbs"]))
        #expect(examples("dose").contains { $0.say == "4 bolus" })
    }

    @Test func examplesCoverTheFormsThatMatter() {
        let dose = examples("dose")
        #expect(dose.contains { $0.expect["kind"] == nil && $0.expect["units"] != nil && $0.asks == "kind" })
        #expect(dose.contains { $0.say.contains("and a half") && $0.expect["units"] == nil && $0.asks == "units" })
        // Above the range: asked for, never recorded as said.
        #expect(dose.contains { $0.say.contains("70 units") && $0.expect["units"] == nil && $0.asks == "units" })
        #expect(dose.contains { $0.say.contains("bose") && $0.expect["kind"] == .string("bolus") })

        let food = examples("food")
        let amountKeys = ["count", "unit", "grams"]
        #expect(food.contains { example in amountKeys.allSatisfy { example.expect[$0] == nil } })
        #expect(food.contains { $0.expect["count"] == .number(2) && $0.expect["unit"] == nil })
        #expect(food.contains { $0.expect["count"] == .number(2) && $0.expect["unit"] == .string("slice") })
        #expect(food.contains { $0.expect["grams"] == .number(150) })
        #expect(food.contains { $0.say == "a pint" && $0.expect == ["food": .string("pint")] })
        #expect(food.contains { $0.expect["place"] != nil })

        #expect(examples("carbohydrate").contains { $0.say == "add 40 grams of carbs" && $0.expect == ["grams": .number(40)] })
        #expect(allExamples.contains { $0.example.expect["time"] != nil })

        let two = allExamples.filter { $0.example.also != nil }
        #expect(two.contains { $0.example.say == "a muffin and 4 units bolus" })
        for (_, example) in two {
            #expect(example.also?.isEmpty == false)
        }
    }

    /// Every expected value is one the request takes, of that value's type and inside its range, so an
    /// example cannot ask the parser or the script for a record `HandEntry` would refuse.
    @Test func expectedValuesFitTheirRequest() throws {
        var checked = 0
        for (request, example) in allExamples {
            try check(example.expect, of: request, said: example.say)
            checked += 1
            for also in example.also ?? [] {
                try check(also.expect, of: try #require(catalogue.described(also.request)), said: example.say)
            }
            if let asks = example.asks {
                #expect(request.values.contains { $0.name == asks }, "\(example.say)")
                #expect(example.expect[asks] == nil, "\(example.say)")
            } else {
                for value in request.values where value.required {
                    #expect(example.expect[value.name] != nil, "\(example.say) lacks \(value.name)")
                }
            }
        }
        #expect(checked >= 30)
    }

    private func check(_ expect: [String: Detail.Value], of request: RequestCatalogue.Described, said: String) throws {
        // A food's amount is said inside its phrase; an example gives it apart, as `FoodPhrase` reads it.
        let amount: [String: String] = request.request == "food" ? ["count": "number", "unit": "words", "grams": "number"] : [:]
        for (name, expected) in expect {
            let value = request.values.first { $0.name == name }
            let type = try #require(value?.type ?? amount[name], "\(said): \(name)")
            switch (type, expected) {
            case ("whole number", .number(let number)):
                #expect(number == number.rounded(), "\(said)")
                #expect(inRange(number, value), "\(said)")
            case ("number to one decimal place", .number(let number)):
                #expect((number * 10).rounded() / 10 == number, "\(said)")
                #expect(inRange(number, value), "\(said)")
            case ("number", .number(let number)):
                #expect(number > 0, "\(said)")
            case ("one of", .string(let kind)):
                #expect(value?.options?[kind] != nil, "\(said)")
            case ("time not later than now", .string(let time)):
                #expect(time.wholeMatch(of: /-[1-9][0-9]* min|[0-2][0-9]:[0-5][0-9]/) != nil, "\(said)")
            case ("words", .string(let words)):
                #expect(!words.isEmpty && words == words.lowercased(), "\(said)")
            default:
                Issue.record("\(said): \(name) is not a \(type)")
            }
        }
    }

    private func inRange(_ number: Double, _ value: RequestCatalogue.Value?) -> Bool {
        guard let range = value?.range else { return true }
        return range.count == 2 && range[0]...range[1] ~= number
    }

    // MARK: The file

    /// 10.4: the description is apart from any one assistant or platform.
    @Test func namesNoAssistantOrPlatform() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/Voice/Requests.json").standardizedFileURL
        let text = try String(contentsOf: file, encoding: .utf8).lowercased()
        for word in ["siri", "apple", "ios", "iphone", "android", "intent", "shortcut", "swift", "medata"] {
            #expect(!text.contains(word), "\(word)")
        }
    }
}
