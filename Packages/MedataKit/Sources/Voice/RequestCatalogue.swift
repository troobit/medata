import Foundation
import Records

/// `Requests.json` decoded: the one description of what can be said, the values each request takes
/// and what it records (10.4). The parser reads it; the tools and the script are held to it by tests.
public struct RequestCatalogue: Decodable, Sendable {
    /// The file is part of the module, so one that does not decode is a fault of the build.
    public static let bundled: RequestCatalogue = {
        do {
            guard let url = Bundle.module.url(forResource: "Requests", withExtension: "json") else {
                fatalError("Requests.json is not in the bundle")
            }
            return try JSONDecoder().decode(RequestCatalogue.self, from: Data(contentsOf: url))
        } catch {
            fatalError("Requests.json does not decode: \(error)")
        }
    }()

    public var requests: [Described]

    public func described(_ name: String) -> Described? {
        requests.first { $0.request == name }
    }

    /// One request, with the title and description a person is shown for it.
    public struct Described: Decodable, Sendable {
        public var request, title, description, records: String
        public var values: [Value]
        public var examples: [Example]
    }

    public struct Value: Decodable, Sendable {
        public var name, type, description: String
        /// The least and the greatest, both taken.
        public var range: [Double]?
        /// Each option as it is stored, with the words that say it.
        public var options: [String: [String]]?
        /// Each option with the words it is misheard as.
        public var heardAs: [String: [String]]?
        public var required: Bool
        /// The question put for this value; nil for one never asked for.
        public var ask: String?
    }

    /// A sentence and the values it gives. A value left out was not said and is not to be filled in.
    public struct Example: Decodable, Sendable {
        public var say: String
        /// A time is minutes from the moment of speaking: `-20 min`.
        public var expect: [String: Detail.Value]
        /// The value still missing, which is asked for.
        public var asks: String?
        /// The further records of a sentence that holds several.
        public var also: [Also]?
    }

    public struct Also: Decodable, Sendable {
        public var request: String
        public var expect: [String: Detail.Value]
    }
}

/// One line of the script said to Siri (7.1): an example, the tools it should reach with their values,
/// and what should be said back.
public struct ScriptCase: Equatable, Sendable {
    public var words: String
    /// In the order said. More than one for a sentence of several records.
    public var calls: [Call]

    public struct Call: Equatable, Sendable {
        /// The name of the tool's type.
        public var tool: String
        public var expected: [String: Expected]
        /// The values that were not said, and are to be empty.
        public var empty: [String]
        /// What the response is to hold; nil for a request that opens a page.
        public var response: String?
    }

    public enum Expected: Equatable, Sendable {
        case whole(Int), decimal(Double), option(String), words(String)
        /// Some words for a time: which ones is the assistant's choice.
        case time
    }

    /// One for each example, in the file's order. The last intakes stated in grams have no name, so a quick add
    /// saved with none is asked for it.
    public static func all(from catalogue: RequestCatalogue) -> [ScriptCase] {
        catalogue.requests.flatMap { described in
            described.examples.map { example in
                let first = Call(described, example.expect)
                let others = (example.also ?? []).compactMap { also in catalogue.described(also.request).map { Call($0, also.expect) } }
                return ScriptCase(words: example.say, calls: [first] + others)
            }
        }
    }
}

extension ScriptCase.Call {
    init(_ described: RequestCatalogue.Described, _ values: [String: Detail.Value]) {
        tool = described.title.split(separator: " ").map(\.capitalized).joined() + "Intent"
        empty = described.values.map(\.name).filter { values[$0] == nil }
        expected = described.values.reduce(into: [:]) { expected, value in
            switch (value.type, values[value.name]) {
            case (_, nil): break
            case ("whole number", .number(let number)): expected[value.name] = .whole(Int(number))
            case (_, .number(let number)): expected[value.name] = .decimal(number)
            case ("one of", .string(let option)): expected[value.name] = .option(option)
            case ("words", .string(let words)): expected[value.name] = .words(words)
            default: expected[value.name] = .time
            }
        }
        response = Self.response(to: described, values)
    }

    /// The question for a value that is missing, or the stored record's line as far as its time.
    private static func response(to described: RequestCatalogue.Described, _ values: [String: Detail.Value]) -> String? {
        if let ask = described.values.first(where: { $0.required && values[$0.name] == nil })?.ask { return ask }
        func number(_ name: String) -> Int? { if case .number(let number) = values[name] { Int(number) } else { nil } }
        func words(_ name: String) -> String? { if case .string(let words) = values[name] { words } else { nil } }
        switch described.request {
        case "dose": return "\(number("units") ?? 0) units \(words("kind") ?? "")"
        // A food's figure is its source's, or is asked for where none has it. Either way it is named.
        case "food": return "carbohydrate"
        case "carbohydrate": return "\(number("grams") ?? 0) g carbohydrate"
        case "glucose":
            guard case .number(let value) = values["value"] else { return nil }
            return "\(EventText.oneDecimal(value)) mmol/L"
        case "activity":
            let kind = EventText.activityKind(words("kind") ?? "")
            return number("minutes").map { "\(kind), \($0) min" } ?? kind
        case "undo": return "Removed: "
        case "save quick add": return words("name").map { "Saved: \($0)" } ?? described.values.first?.ask
        default: return nil
        }
    }
}
