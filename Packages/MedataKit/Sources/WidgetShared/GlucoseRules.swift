import Foundation

/// The rules of glucose, compiled once and used by the app and the widgets, so both give the same
/// answer at the same instant (glucose design, Shared types and rules; 8.3).
public enum GlucoseRules {
    /// The readings a trend is fitted to are those of this long before the instant (8.5).
    public static let trendWindow: TimeInterval = 30 * 60
    /// A trend needs readings at least this far apart (8.5).
    static let trendSpan: TimeInterval = 10 * 60

    // MARK: Values

    /// mg/dL divided by 18.0182 and rounded to one decimal place (1.3). Called once, where a
    /// response is decoded.
    public static func mmol(fromMgPerDl value: Double) -> Double {
        (value / 18.0182 * 10).rounded(.toNearestOrAwayFromZero) / 10
    }

    /// A value in whole tenths of a mmol/L, which is how two values are compared (2.3).
    public static func tenths(_ mmol: Double) -> Int {
        Int((mmol * 10).rounded())
    }

    /// Low below the lower bound, high above the upper, in range otherwise (9.3).
    public static func status(_ mmol: Double, in range: TargetRange) -> GlucoseStatus {
        if mmol < range.lower { return .low }
        if mmol > range.upper { return .high }
        return .inRange
    }

    // MARK: Time

    /// Whole milliseconds since 1970, as a reading's time is stored.
    ///
    /// A `Date` holds seconds as a `Double`, so a whole millisecond can read as slightly less than
    /// itself; the microsecond added before flooring gives a stored time back as the same count.
    public static func milliseconds(of time: Date) -> Int64 {
        Int64((time.timeIntervalSince1970 * 1000 + 0.001).rounded(.down))
    }

    /// The wall-clock minute nearest `time`, counted from 1970; a time exactly between two minutes
    /// belongs to the later (2.1).
    public static func minute(of time: Date) -> Int64 {
        Int64((Double(milliseconds(of: time) + 30_000) / 60_000).rounded(.down))
    }

    // MARK: Current glucose and trend

    /// The current glucose at `instant` (8.1): the latest `bgl` point taken within `holdWindow`
    /// before it; with none, the latest point of either provenance; with none, nil. A point timed
    /// after `instant` does not count.
    public static func current(_ points: [GlucosePoint], holdWindow: TimeInterval, at instant: Date) -> GlucosePoint? {
        let past = points.filter { $0.time <= instant }
        let held = past.filter { $0.provenance == .bgl && $0.time >= instant - holdWindow }
        return latest(held) ?? latest(past)
    }

    /// The trend at `instant` (8.5, 8.6): the least-squares slope of the `cgm` points of the 30
    /// minutes before it when at least two span 10 minutes; otherwise of the `bgl` points on the
    /// same condition; otherwise nil.
    public static func trend(_ points: [GlucosePoint], at instant: Date) -> Trend? {
        let window = points.filter { $0.time <= instant && $0.time >= instant - trendWindow }
        guard let slope = slope(window.filter { $0.provenance == .cgm }) ?? slope(window.filter { $0.provenance == .bgl }) else {
            return nil
        }
        let rising = slope > 0
        // A slope equal to a threshold is in the state above it. The allowance absorbs the
        // rounding of the fit, which can leave such a slope a few units in the last place below.
        switch abs(slope) + 1e-9 {
        case ..<0.056: return .steady
        case ..<0.111: return rising ? .risingSlowly : .fallingSlowly
        case ..<0.166: return rising ? .rising : .falling
        default: return rising ? .risingFast : .fallingFast
        }
    }

    /// The current glucose at `instant` with the trend at that instant; nil with no reading.
    public static func currentGlucose(_ points: [GlucosePoint], holdWindow: TimeInterval, at instant: Date) -> CurrentGlucose? {
        current(points, holdWindow: holdWindow, at: instant).map { CurrentGlucose(point: $0, trend: trend(points, at: instant)) }
    }

    // MARK: Private

    /// The point with the latest time; of two at one time, the one stored later.
    private static func latest(_ points: [GlucosePoint]) -> GlucosePoint? {
        points.max { ($0.time, $0.seq ?? .max) < ($1.time, $1.seq ?? .max) }
    }

    /// The ordinary least-squares slope of mmol/L on minutes; nil for fewer than two points or
    /// points spanning under 10 minutes.
    private static func slope(_ points: [GlucosePoint]) -> Double? {
        guard points.count >= 2, let first = points.map(\.time).min(), let last = points.map(\.time).max(),
              last.timeIntervalSince(first) >= trendSpan else { return nil }
        let count = Double(points.count)
        let xs = points.map { $0.time.timeIntervalSince(first) / 60 }
        let meanX = xs.reduce(0, +) / count
        let meanY = points.reduce(0) { $0 + $1.mmol } / count
        var covariance = 0.0, variance = 0.0
        for (x, point) in zip(xs, points) {
            covariance += (x - meanX) * (point.mmol - meanY)
            variance += (x - meanX) * (x - meanX)
        }
        return covariance / variance
    }
}
