import Foundation

/// Where a reading came from: a sensor (`cgm`) or a meter (`bgl`), shown as stored (glucose 1.1, 1.5).
public enum Provenance: String, Codable, Sendable {
    case cgm, bgl
}

/// One reading as the rules, the snapshot and the widgets see it (glucose 1.1).
public struct GlucosePoint: Codable, Sendable, Equatable {
    public let time: Date
    /// mmol/L to one decimal place.
    public let mmol: Double
    public let provenance: Provenance
    /// The stored reading's `seq`; nil for a point a widget fetched that the app has not stored.
    public let seq: Int64?

    public init(time: Date, mmol: Double, provenance: Provenance, seq: Int64?) {
        self.time = time
        self.mmol = mmol
        self.provenance = provenance
        self.seq = seq
    }
}

/// The seven trend states of glucose 8.6.
public enum Trend: String, Codable, Sendable, CaseIterable {
    case fallingFast, falling, fallingSlowly, steady, risingSlowly, rising, risingFast
}

/// A reading against the target range (glucose 9.3).
public enum GlucoseStatus: Sendable {
    case low, inRange, high
}

/// The target range in mmol/L, both bounds included (glucose 9.1).
public struct TargetRange: Codable, Sendable, Equatable {
    public let lower: Double
    public let upper: Double

    public init(lower: Double, upper: Double) {
        self.lower = lower
        self.upper = upper
    }
}

/// The current glucose at an instant and the trend at that instant (glucose 8.1, 8.5).
public struct CurrentGlucose: Sendable, Equatable {
    public let point: GlucosePoint
    public let trend: Trend?

    public init(point: GlucosePoint, trend: Trend?) {
        self.point = point
        self.trend = trend
    }
}
