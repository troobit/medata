// Records: the event log and the rules of hand entry. Depends only on Platform (records design).
import Foundation

/// What kind of fact an event records, stored as text. The set is open: a type this build does
/// not know is stored and read like any other (records 1.1, 1.2). A glucose reading is a
/// `Reading`, not an `Event`.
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

/// A class of record that is listed, filtered and announced together (records 9.2). An event's
/// stream is its type and a reading's is its kind. Not `Stream`, which Foundation already names
/// (decision Q22).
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

/// One stored event (records 1.1). The constants are what `EventLog.update` cannot change (8.2).
public struct Event: Identifiable, Equatable, Sendable {
    /// Insertion order; never reused.
    public let seq: Int64
    public let id: UUID
    public let type: EventType
    /// A whole number of milliseconds (1.3).
    public var time: Date
    /// The device's time zone when the event was written, by IANA name (1.7).
    public let zone: String
    /// That zone's offset from UTC when the event was written, in minutes east (1.7).
    public let zoneOffset: Int
    public var value: Double?
    public var kind: String?
    public let mark: String?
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

/// One stored glucose reading (records 1.1). Its identity is its `seq`.
public struct Reading: Identifiable, Equatable, Sendable {
    /// Insertion order; never reused.
    public let seq: Int64
    /// A whole number of milliseconds (1.3).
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

/// A stored record of either table, named without its values: an event by its identity, a reading by its `seq`.
public enum RecordRef: Hashable, Codable, Sendable {
    case event(UUID)
    case reading(Int64)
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

/// What one committed transaction wrote, changed or touched (records 1.4).
public struct EventChange: Equatable, Sendable {
    public let streams: Set<RecordStream>
    /// From the earliest to the latest time of the records concerned, counting both the time a
    /// record left and the time it moved to. Nil means everything.
    public let span: ClosedRange<Date>?
}

public enum EventLogError: Error {
    /// The event or reading to change is not stored.
    case notFound
}

extension Date {
    /// The `Date` of a stored time.
    public init(milliseconds: Int64) {
        // From the reference date, which leaves a `Date` the most precision it can hold.
        self.init(timeIntervalSinceReferenceDate: Double(milliseconds - 978_307_200_000) / 1000)
    }

    /// Whole milliseconds since 1970 UTC, floored (records 1.3).
    ///
    /// A `Date` holds seconds as a `Double`, which near the present is exact to about a ten-thousandth
    /// of a millisecond, so a whole millisecond can read as slightly less than itself. The
    /// microsecond added before flooring makes a stored time come back as the same count.
    public var milliseconds: Int64 {
        Int64((timeIntervalSince1970 * 1000 + 0.001).rounded(.down))
    }
}
