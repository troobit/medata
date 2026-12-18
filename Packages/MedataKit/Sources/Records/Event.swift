import Foundation

/// An event's type, stored as text. A glucose reading is a `Reading`, not an `Event`. Types are
/// open: a value not listed here is stored and read like any other (1.1, 1.2).
public struct EventType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let meal = EventType(rawValue: "meal")
    public static let intake = EventType(rawValue: "intake")
    public static let insulin = EventType(rawValue: "insulin")
    public static let activity = EventType(rawValue: "activity")
}

/// The filter classes of 9.2. An event's stream is its type and a reading's is its kind.
///
/// Not named `Stream`: that is ambiguous with Foundation's `Stream` in every module that imports
/// both.
public struct RecordStream: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let meal = RecordStream(rawValue: "meal")
    public static let intake = RecordStream(rawValue: "intake")
    public static let insulin = RecordStream(rawValue: "insulin")
    public static let bgl = RecordStream(rawValue: "bgl")
    public static let cgm = RecordStream(rawValue: "cgm")
    public static let activity = RecordStream(rawValue: "activity")
}

/// One recorded fact (1.1). `EventLog` creates every `Event`; the constants are what `update`
/// cannot change (8.2, 1.7).
public struct Event: Identifiable, Equatable, Sendable {
    /// Insertion order; never reused.
    public let seq: Int64
    public let id: UUID
    public let type: EventType
    /// Whole milliseconds (1.3).
    public var time: Date
    /// IANA name of the device's zone at the write (1.7).
    public let zone: String
    /// Minutes east of UTC at the write (1.7).
    public let zoneOffset: Int
    public var value: Double?
    public var kind: String?
    public let mark: String?
    /// A type's own fields. Whoever changes it sets only its own keys, so keys another module wrote
    /// are kept on update.
    public var detail: Detail

    public var stream: RecordStream { RecordStream(rawValue: type.rawValue) }
}

/// What a writer supplies for a new event; `EventLog` adds `seq` and the zone.
public struct EventDraft: Sendable {
    public var id: UUID
    public var type: EventType
    public var time: Date
    public var value: Double?
    public var kind: String?
    public var mark: String?
    public var detail: Detail

    public init(
        id: UUID = UUID(), type: EventType, time: Date, value: Double? = nil, kind: String? = nil, mark: String? = nil,
        detail: Detail = [:]
    ) {
        self.id = id
        self.type = type
        self.time = time
        self.value = value
        self.kind = kind
        self.mark = mark
        self.detail = detail
    }
}

/// One glucose reading (1.1). Its identity is its `seq`, and it has no `detail`: what one source
/// needs to know about a reading is in that module's own table, keyed by `seq`.
public struct Reading: Identifiable, Equatable, Sendable {
    /// The reading's identity; never reused.
    public let seq: Int64
    public var time: Date
    /// mmol/L.
    public var value: Double
    /// `cgm` or `bgl`.
    public let kind: String
    /// `manual`, or the source's name.
    public let mark: String
    public let zone: String
    public let zoneOffset: Int

    public var id: Int64 { seq }

    public var stream: RecordStream { RecordStream(rawValue: kind) }
}

/// What a writer supplies for a new reading; `EventLog` adds `seq` and the zone.
public struct ReadingDraft: Sendable {
    public var time: Date
    public var value: Double
    public var kind: String
    public var mark: String

    public init(time: Date, value: Double, kind: String, mark: String) {
        self.time = time
        self.value = value
        self.kind = kind
        self.mark = mark
    }
}

/// An event's `detail`: a JSON object, stored as text and `NULL` when empty.
public typealias Detail = [String: DetailValue]

/// Any JSON value, so a key written by another module or a later build survives a read and an
/// update unchanged (1.2).
public enum DetailValue: Equatable, Sendable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([DetailValue])
    case object([String: DetailValue])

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
        } else if let array = try? container.decode([DetailValue].self) {
            self = .array(array)
        } else {
            self = .object(try container.decode([String: DetailValue].self))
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

extension DetailValue {
    /// The number, where this is one.
    public var number: Double? {
        if case .number(let number) = self { number } else { nil }
    }

    /// The string, where this is one.
    public var string: String? {
        if case .string(let string) = self { string } else { nil }
    }
}

extension Date {
    /// Whole milliseconds since 1970 UTC, floored (1.3). A `Date` holds seconds as a `Double`, so one
    /// built from a whole millisecond can read a fraction below it; the microsecond's allowance
    /// keeps that millisecond, and a time read and written again does not drift.
    var milliseconds: Int64 {
        Int64((timeIntervalSince1970 * 1000 + 0.001).rounded(.down))
    }

    /// From the reference date, which keeps the most precision a `Date` can hold.
    init(milliseconds: Int64) {
        self.init(timeIntervalSinceReferenceDate: Double(milliseconds - 978_307_200_000) / 1000)
    }
}
