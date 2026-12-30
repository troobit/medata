import Foundation
import Records

/// The description of what can be said, decoded from `Requests.json` (voice design, The description).
/// The parser reads its kind words, mishearings and questions here; the tools and the script are
/// held to it by tests.
public struct RequestCatalogue: Decodable, Sendable {
    /// `Requests.json`, decoded once. The file is the module's own resource, so a failure is a fault of the build.
    public static let bundled: RequestCatalogue = {
        guard let file = Bundle.module.url(forResource: "Requests", withExtension: "json"),
            let catalogue = try? JSONDecoder().decode(RequestCatalogue.self, from: Data(contentsOf: file))
        else { preconditionFailure("Requests.json is missing from the Voice module or does not decode") }
        return catalogue
    }()

    public var requests: [Described]

    public func described(_ name: String) -> Described? {
        requests.first { $0.request == name }
    }

    /// One request: what it is called, what it records, the values it takes and sentences that ask for it.
    public struct Described: Decodable, Sendable {
        public var request, records: String
        /// What a tool that takes the request is called and described as; nil for a request that only opens a page.
        public var title, description: String?
        public var values: [Value]
        public var examples: [Example]
    }

    /// One value of a request. `type` is `whole number`, `number to one decimal place`, `one of`,
    /// `time not later than now` or `words`.
    public struct Value: Decodable, Sendable {
        public var name, type: String
        /// What the value is called and described as, to whatever fills it in.
        public var title, description: String?
        /// The least and the greatest, both allowed.
        public var range: [Double]?
        /// For `one of`: each kind as it is recorded, with the words that mean it, itself among them.
        public var options: [String: [String]]?
        /// Words the phone has heard in place of a kind.
        public var heardAs: [String: [String]]?
        public var required: Bool
        /// The question asked where the value is missing.
        public var ask: String
    }

    /// A sentence and the values it should give. A value absent from `expect` was not said.
    ///
    /// A time is `-20 min`, that long before now, or `14:05`, today's. A food's `food` is its words
    /// without the amount, which is given beside it as `FoodPhrase` reads it: `grams`, or `count`
    /// with its `unit` where one was said.
    public struct Example: Decodable, Sendable {
        public var say: String
        public var expect: [String: Detail.Value]
        /// The value that is asked for, where the sentence lacks one or gives one outside its range.
        public var asks: String?
        /// The records the same sentence holds after the first, in the order said.
        public var also: [Also]?
    }

    public struct Also: Decodable, Sendable {
        public var request: String
        public var expect: [String: Detail.Value]
    }
}

/// One example of the description as the script says it to an assistant (voice 7.1): the words, the tool that
/// should be called, the values it should be called with, the values that should be left empty, and what the
/// response should contain. The Mac's report prints a kept request in the same form.
public struct ScriptCase: Equatable, Sendable, CustomStringConvertible {
    /// What a value should be. Words reach a tool as they were said, so a food and a time are not held to one spelling.
    public enum Expected: Equatable, Sendable {
        case equals(Detail.Value)
        /// Text holding these words, in any case: a food, whose amount travels with it.
        case contains(String)
        /// Any value: a time, which the tool takes as the words said.
        case present
    }

    /// The request's name in the description.
    public var request: String
    public var say: String
    /// The tool's type name.
    public var tool: String
    public var values: [String: Expected]
    /// The values that were not said, in the description's order. A value put there was made up.
    public var empty: [String]
    /// Words the response should contain, in any case: the record's line without its time, the question for the
    /// value asked for, or the food. Nil for a tool that only opens a page.
    public var response: String?

    /// The tool that takes each request.
    public static let tools = [
        "dose": "AddInsulinDoseIntent", "food": "RecordFoodIntent", "carbohydrate": "AddCarbohydrateIntent",
        "glucose": "RecordGlucoseIntent", "activity": "RecordActivityIntent", "undo": "UndoLastRecordIntent",
        "save quick add": "SaveQuickAddIntent", "capture": "CaptureIntent", "log dose": "LogDoseIntent", "speak": "SpeakIntent",
    ]

    /// One case for each example, in the file's order. A sentence holding several records is left out: only the
    /// entry sheet takes one (Q31).
    public static func all(from catalogue: RequestCatalogue = .bundled) -> [ScriptCase] {
        catalogue.requests.flatMap { described in
            described.examples.filter { $0.also == nil }.compactMap { ScriptCase(described, $0) }
        }
    }

    init?(_ described: RequestCatalogue.Described, _ example: RequestCatalogue.Example) {
        guard let tool = Self.tools[described.request] else { return nil }
        var values: [String: Expected] = [:]
        for value in described.values {
            switch (value.name, example.expect[value.name]) {
            case (_, nil): break
            case ("time", _): values[value.name] = .present
            case ("food", .string(let food)): values[value.name] = .contains(food)
            case (_, let expected?): values[value.name] = .equals(expected)
            }
        }
        self.init(
            request: described.request, say: example.say, tool: tool, values: values,
            empty: described.values.map(\.name).filter { values[$0] == nil },
            response: Self.response(to: example, of: described)
        )
    }

    public init(request: String, say: String, tool: String, values: [String: Expected], empty: [String], response: String?) {
        self.request = request
        self.say = say
        self.tool = tool
        self.values = values
        self.empty = empty
        self.response = response
    }

    /// The question for the value an example asks for, or else the line its record gives, as far as the example fixes it.
    private static func response(to example: RequestCatalogue.Example, of described: RequestCatalogue.Described) -> String? {
        if let asks = example.asks {
            return described.values.first { $0.name == asks }?.ask
        }
        func number(_ name: String) -> Double? {
            if case .number(let value) = example.expect[name] { value } else { nil }
        }
        func text(_ name: String) -> String? {
            if case .string(let value) = example.expect[name] { value } else { nil }
        }
        switch described.request {
        case "dose":
            guard let units = number("units"), let kind = text("kind") else { return nil }
            return "\(Int(units)) \(units == 1 ? "unit" : "units") \(kind)"
        case "carbohydrate":
            return number("grams").map { "\(Int($0)) g carbohydrate" }
        case "glucose":
            return number("value").map { "\($0.formatted(.number.precision(.fractionLength(1)))) mmol/L" }
        case "activity":
            guard let kind = text("kind") else { return nil }
            return EventText.activityKind(kind) + (number("minutes").map { ", \(Int($0)) min" } ?? "")
        case "food":
            return text("food")
        case "undo":
            return "Removed"
        case "save quick add":
            // The record before it in the script is a stated figure, which has no name of its own.
            return text("name") == nil ? described.values.first { $0.name == "name" }?.ask : "Saved"
        default:
            return nil
        }
    }

    /// `"add 4 units" → AddInsulinDoseIntent(units: 4; empty: kind, time) says "Bolus or basal?"`
    public var description: String {
        let given = values.sorted { $0.key < $1.key }.map { name, expected in
            switch expected {
            case .equals(.number(let number)): "\(name): \(number.formatted())"
            case .equals(.string(let text)): "\(name): \(text)"
            case .equals(let other): "\(name): \(other)"
            case .contains(let words): "\(name): …\(words)…"
            case .present: "\(name): said"
            }
        }
        let values = (given + (empty.isEmpty ? [] : ["empty: " + empty.joined(separator: ", ")])).joined(separator: "; ")
        return "\"\(say)\" → \(tool)(\(values))" + (response.map { " says \"\($0)\"" } ?? "")
    }
}
