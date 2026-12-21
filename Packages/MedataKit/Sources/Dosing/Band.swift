import Foundation

/// An instant with the offset from UTC that gives its local time. A stored record's is the offset
/// stored on it; a new entry's and the present moment's is the device's at that instant (2.2).
public struct LocalInstant: Hashable, Codable, Sendable {
    public var instant: Date
    /// Minutes east of UTC.
    public var utcOffsetMinutes: Int

    public init(_ instant: Date, utcOffsetMinutes: Int) {
        self.instant = instant
        self.utcOffsetMinutes = utcOffsetMinutes
    }

    /// The instant in `zone`, with the offset the zone has then.
    public init(_ instant: Date, in zone: TimeZone) {
        self.init(instant, utcOffsetMinutes: zone.secondsFromGMT(for: instant) / 60)
    }

    /// The local time of day in whole minutes from midnight, 0 to 1439. It is the instant plus
    /// the offset; no time-zone database is read.
    public var minuteOfDay: Int {
        let minutes = Int((instant.timeIntervalSince1970 / 60).rounded(.down)) + utcOffsetMinutes
        return (minutes % 1440 + 1440) % 1440
    }
}

/// The four parts of the day, each with its own ratio and sensitivity (2.1). The hours are fixed.
public enum Band: String, CaseIterable, Codable, Sendable, CodingKeyRepresentable {
    case overnight, breakfast, lunch, dinner

    /// The band the local hour falls in: from 00:00, 06:00, 11:00 and 16:00. A boundary hour
    /// belongs to the band it starts.
    public init(_ at: LocalInstant) {
        switch at.minuteOfDay / 60 {
        case ..<6: self = .overnight
        case ..<11: self = .breakfast
        case ..<16: self = .lunch
        default: self = .dinner
        }
    }

    /// The ratio in g/U of a band the user has not set (2.4).
    public static let defaultRatio: [Band: Tenths] = [
        .overnight: Tenths(raw: 100), .breakfast: Tenths(raw: 50), .lunch: Tenths(raw: 100), .dinner: Tenths(raw: 100),
    ]
}
