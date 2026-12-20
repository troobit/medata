import Foundation

/// How a reading was taken: by a sensor (`cgm`) or a meter (`bgl`). The raw value is what is stored
/// and what every surface shows, unexplained (glucose 1.5).
public enum Provenance: String, Codable, Sendable {
    case cgm, bgl
}

/// One glucose reading as the rules and the surfaces use it (glucose design, Shared types).
public struct GlucosePoint: Codable, Sendable, Equatable {
    /// When the reading was taken; its age is counted from here (8.4).
    public let time: Date
    /// mmol/L, to one decimal place.
    public let mmol: Double
    public let provenance: Provenance
    /// The stored reading's identity; nil for a point a widget fetched.
    public let seq: Int64?

    public init(time: Date, mmol: Double, provenance: Provenance, seq: Int64?) {
        self.time = time
        self.mmol = mmol
        self.provenance = provenance
        self.seq = seq
    }
}

/// The seven states a trend is shown as (8.6).
public enum Trend: String, Codable, Sendable, CaseIterable {
    case fallingFast, falling, fallingSlowly, steady, risingSlowly, rising, risingFast
}

/// Where a value sits against the target range (9.3). It decides a colour and nothing else (9.6).
public enum GlucoseStatus: Sendable {
    case low, inRange, high
}

/// The target range, both bounds included (9.1).
public struct TargetRange: Codable, Sendable, Equatable {
    public let lower, upper: Double

    public init(lower: Double, upper: Double) {
        self.lower = lower
        self.upper = upper
    }
}

/// The current glucose at an instant with the trend at that instant (8.1, 8.5).
public struct CurrentGlucose: Sendable, Equatable {
    public let point: GlucosePoint
    public let trend: Trend?

    public init(point: GlucosePoint, trend: Trend?) {
        self.point = point
        self.trend = trend
    }
}
