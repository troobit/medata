import Foundation

/// An event's own fields: a JSON object, stored as text. A module reads and sets its own keys
/// and leaves the rest as they are, so keys another module or a later build wrote on the same
/// event survive an update (records design, Event log).
public struct Detail: Equatable, Sendable, ExpressibleByDictionaryLiteral {
    public enum Value: Equatable, Sendable {
        case null
        case bool(Bool)
        case number(Double)
        case string(String)
        case array([Value])
        case object([String: Value])
    }

    public var values: [String: Value]

    public init(_ values: [String: Value] = [:]) {
        self.values = values
    }

    public init(dictionaryLiteral elements: (String, Value)...) {
        values = Dictionary(elements) { _, last in last }
    }

    /// Setting nil removes the key.
    public subscript(key: String) -> Value? {
        get { values[key] }
        set { values[key] = newValue }
    }

    /// The stored text, or nil for an object with no keys, which is stored as NULL.
    var json: String? {
        get throws {
            guard !values.isEmpty else { return nil }
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return String(decoding: try encoder.encode(values), as: UTF8.self)
        }
    }

    init(json: String?) throws {
        guard let json else {
            self.init()
            return
        }
        self.init(try JSONDecoder().decode([String: Value].self, from: Data(json.utf8)))
    }
}

extension Detail.Value: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let array = try? container.decode([Detail.Value].self) {
            self = .array(array)
        } else {
            self = .object(try container.decode([String: Detail.Value].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let bool): try container.encode(bool)
        case .number(let number): try container.encode(number)
        case .string(let string): try container.encode(string)
        case .array(let array): try container.encode(array)
        case .object(let object): try container.encode(object)
        }
    }
}
