import Foundation
import Records

/// An instant with the offset from UTC of the place it belongs to: a record's stored offset, or
/// the device's at that instant for a new entry and the present moment (dosing 2.2).
public struct LocalInstant: Hashable, Codable, Sendable {
    /// A whole number of milliseconds, as records are stored, so a calculation worked out from
    /// this value is the one worked out from it once stored.
    public let instant: Date
    /// Minutes east of UTC.
    public let utcOffsetMinutes: Int

    public init(_ instant: Date, utcOffsetMinutes: Int) {
        self.instant = Date(milliseconds: instant.milliseconds)
        self.utcOffsetMinutes = utcOffsetMinutes
    }

    /// With the offset `zone` has at that instant: the device's zone for a new entry and the present.
    public init(_ instant: Date, in zone: TimeZone) {
        self.init(instant, utcOffsetMinutes: zone.secondsFromGMT(for: instant) / 60)
    }

    /// A stored event's time, with the offset stored on it.
    public init(of event: Event) {
        self.init(event.time, utcOffsetMinutes: event.zoneOffset)
    }

    /// The local time of day in whole minutes since midnight, from the offset alone.
    var minuteOfDay: Int {
        let day: Int64 = 24 * 60 * 60_000
        let local = instant.milliseconds + Int64(utcOffsetMinutes) * 60_000
        return Int(((local % day) + day) % day / 60_000)
    }
}

/// The four parts of the day, each with its own ratio and sensitivity (2.1).
public enum Band: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    /// From 00:00, 06:00, 11:00 and 16:00. A boundary hour belongs to the band it starts.
    case overnight, breakfast, lunch, dinner

    public init(_ at: LocalInstant) {
        self = switch at.minuteOfDay / 60 {
        case ..<6: .overnight
        case ..<11: .breakfast
        case ..<16: .lunch
        default: .dinner
        }
    }

    /// The ratio in g/U until the user sets one (2.4).
    public var defaultRatio: Tenths {
        Tenths(raw: self == .breakfast ? 50 : 100)
    }
}
