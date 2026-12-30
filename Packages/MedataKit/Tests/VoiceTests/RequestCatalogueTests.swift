import Foundation
import Records
import Testing
import Voice

struct RequestCatalogueTests {
    private let catalogue = RequestCatalogue.bundled

    private func value(_ name: String, of request: String) throws -> RequestCatalogue.Value {
        let described = try #require(catalogue.described(request))
        return try #require(described.values.first { $0.name == name })
    }

    private func examples(_ request: String) throws -> [RequestCatalogue.Example] {
        try #require(catalogue.described(request)).examples
    }

    // MARK: The requests and their values

    @Test func holdsEachRequestOnce() {
        #expect(catalogue.requests.map(\.request) == [
            "dose", "food", "carbohydrate", "glucose", "activity", "undo", "save quick add", "capture", "log dose", "speak",
        ])
        #expect(catalogue.described("insulin") == nil)
    }

    @Test func eachRequestTakesTheValuesOfItsRecord() throws {
        let expected: [String: (required: [String], optional: [String])] = [
            "dose": (["units", "kind"], ["time"]),
            "food": (["food"], ["place", "time"]),
            "carbohydrate": (["grams"], ["name", "time"]),
            "glucose": (["value"], ["time"]),
            "activity": (["kind"], ["minutes", "time"]),
            "undo": ([], []),
            "save quick add": ([], ["name"]),
            "capture": ([], []),
            "log dose": ([], []),
            "speak": ([], []),
        ]
        for described in catalogue.requests {
            let names = try #require(expected[described.request])
            #expect(described.values.filter(\.required).map(\.name) == names.required, "\(described.request)")
            #expect(described.values.filter { !$0.required }.map(\.name) == names.optional, "\(described.request)")
        }
    }

    @Test func rangesAreHandEntrys() throws {
        func bounds(_ range: ClosedRange<Int>, over divisor: Double = 1) -> [Double] {
            [Double(range.lowerBound) / divisor, Double(range.upperBound) / divisor]
        }
        #expect(try value("units", of: "dose").range == bounds(HandEntry.units))
        #expect(try value("grams", of: "carbohydrate").range == bounds(HandEntry.carbs))
        #expect(try value("value", of: "glucose").range == bounds(HandEntry.glucoseTenths, over: 10))
        #expect(try value("minutes", of: "activity").range == bounds(HandEntry.minutes))
        #expect(catalogue.requests.flatMap(\.values).filter { $0.range != nil }.count == 4)
    }

    @Test func kindsAreTheOnesStored() throws {
        let dose = try #require(try value("kind", of: "dose").options)
        #expect(Set(dose.keys) == Set(InsulinKind.allCases.map(\.rawValue)))
        let activity = try #require(try value("kind", of: "activity").options)
        #expect(Set(activity.keys) == Set(ActivityKind.allCases.map(\.rawValue)))
    }

    /// A word that meant two kinds would record one the user did not say.
    @Test(arguments: ["dose", "activity"]) func noWordMeansTwoKinds(request: String) throws {
        let kind = try value("kind", of: request)
        let options = try #require(kind.options)
        let words = Array(options.values.joined()) + Array((kind.heardAs ?? [:]).values.joined())
        #expect(Set(words).count == words.count)
        #expect(words.allSatisfy { $0 == $0.lowercased() && !$0.isEmpty })
        #expect(Set((kind.heardAs ?? [:]).keys).isSubset(of: options.keys))
    }

    @Test func kindsAreKnownByTheirMishearings() throws {
        #expect(try value("kind", of: "dose").heardAs == ["bolus": ["bose", "bolas"], "basal": ["basil"]])
    }

    @Test func questionsAreWordedAsAsked() throws {
        #expect(try value("units", of: "dose").ask == "How many units?")
        #expect(try value("kind", of: "dose").ask == "Bolus or basal?")
        #expect(try value("grams", of: "carbohydrate").ask == "How many grams of carbohydrate?")
        #expect(try value("name", of: "save quick add").ask == "What should it be called?")
        for value in catalogue.requests.flatMap(\.values) {
            if value.name == "time" { #expect(value.ask == "When was it?") }
            if value.required { #expect(value.ask?.isEmpty == false, "\(value.name)") }
        }
    }

    @Test func everythingIsDescribed() {
        for described in catalogue.requests {
            #expect(!described.title.isEmpty && !described.description.isEmpty && !described.records.isEmpty)
            #expect(described.values.allSatisfy { !$0.description.isEmpty })
        }
    }

    // MARK: The examples

    @Test func thereAreEnoughExamples() {
        for described in catalogue.requests {
            #expect(described.examples.count >= 3, "\(described.request)")
        }
        let said = catalogue.requests.flatMap(\.examples).map(\.say)
        #expect(said.count >= 30)
        #expect(Set(said).count == said.count)
    }

    /// The script and the parser are judged by the examples, so each has to be a record the app could write.
    @Test func examplesExpectOnlyWhatTheirRequestTakes() throws {
        for described in catalogue.requests {
            for example in described.examples {
                try check(example.expect, asks: example.asks, of: described, in: example.say)
                for other in example.also ?? [] {
                    try check(other.expect, asks: nil, of: try #require(catalogue.described(other.request)), in: example.say)
                }
            }
        }
    }

    private func check(
        _ expect: [String: Detail.Value], asks: String?, of described: RequestCatalogue.Described, in say: String
    ) throws {
        for (name, expected) in expect {
            let value = try #require(described.values.first { $0.name == name }, "\(say): \(name)")
            switch expected {
            case .number(let number):
                let range = try #require(value.range, "\(say): \(name)")
                #expect(number >= range[0] && number <= range[1], "\(say): \(name)")
                if value.type == "whole number" { #expect(number == number.rounded(), "\(say): \(name)") }
            case .string(let text):
                #expect(value.range == nil, "\(say): \(name)")
                if let options = value.options { #expect(options[text] != nil, "\(say): \(name)") }
                if name == "time" { #expect(text.wholeMatch(of: /-[1-9]\d* min/) != nil, "\(say)") }
            default:
                Issue.record("\(say): \(name) is neither a number nor text")
            }
        }
        // What is asked for is the first required value not said, and nothing else.
        #expect(described.values.first { $0.required && expect[$0.name] == nil }?.name == asks, "\(say)")
    }

    @Test func examplesCoverTheWaysOfSayingIt() throws {
        let dose = try examples("dose"), food = try examples("food")
        func has(_ examples: [RequestCatalogue.Example], _ words: String, asks: String? = nil) -> Bool {
            examples.contains { $0.say.contains(words) && $0.asks == asks }
        }
        #expect(has(dose, "add 4 units bolus"))
        #expect(dose.contains { $0.say == "add 4 units" && $0.expect == ["units": .number(4)] && $0.asks == "kind" })
        #expect(dose.contains { $0.say.contains("and a half units") && $0.expect["units"] == nil && $0.asks == "units" })
        #expect(dose.contains { $0.expect["time"] == .string("-20 min") })
        #expect(has(food, "record a muffin"))
        #expect(has(food, "two muffins"))
        #expect(has(food, "150 grams of rice"))
        #expect(has(food, "a pint"))
        #expect(has(food, "fish and chips"))
        #expect(food.contains { $0.expect["place"] != nil })
        #expect(has(try examples("carbohydrate"), "40 grams of carbs"))
        let two = try #require(food.first { $0.say == "a muffin and 4 units bolus" })
        #expect(two.also?.map(\.request) == ["dose"])
        #expect(two.also?.first?.expect == ["units": .number(4), "kind": .string("bolus")])
    }
}
