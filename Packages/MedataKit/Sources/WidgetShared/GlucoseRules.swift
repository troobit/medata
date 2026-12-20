import Foundation

/// The glucose rules, compiled once and used by the app and the widgets, so both give the same
/// answer at the same instant (glucose design, Shared types and rules).
///
/// Times are compared in whole milliseconds, as the event log stores them, so a reading exactly on
/// the edge of a window is counted the same way however its `Date` was made.
public enum GlucoseRules {
    /// The divisor of glucose 1.3.
    static let mgPerDlPerMmol = 18.0182
    /// The window the trend is fitted over (8.5).
    static let trendWindow: Int64 = 30 * 60_000
    /// The span the readings of one provenance must cover for a trend (8.5).
    static let trendSpan: Int64 = 10 * 60_000

    /// mmol/L to one decimal place, rounded once, half away from zero (1.3).
    public static func mmol(fromMgPerDl value: Double) -> Double {
        (value / mgPerDlPerMmol * 10).rounded(.toNearestOrAwayFromZero) / 10
    }

    /// The wall-clock minute a reading belongs to, counted from 1970: the nearest, and the later
    /// of two when it is exactly between them (2.1).
    public static func minute(of time: Date) -> Int64 {
        let shifted = milliseconds(time) + 30_000
        // Floored, so a time before 1970 belongs to the right minute too.
        return shifted >= 0 ? shifted / 60_000 : (shifted - 59_999) / 60_000
    }

    /// The latest `bgl` reading taken within `holdWindow` before `instant`; with none, the latest
    /// reading taken at or before `instant`; with none, nil (8.1). A later reading never counts.
    /// Of two readings at one time, the one later in `points` wins.
    public static func current(_ points: [GlucosePoint], holdWindow: TimeInterval, at instant: Date) -> GlucosePoint? {
        let now = milliseconds(instant)
        let holdStart = now - Int64((holdWindow * 1000).rounded())
        var held: GlucosePoint?
        var latest: GlucosePoint?
        for point in points {
            let time = milliseconds(point.time)
            guard time <= now else { continue }
            if point.provenance == .bgl, time >= holdStart, held.map({ point.time >= $0.time }) ?? true {
                held = point
            }
            if latest.map({ point.time >= $0.time }) ?? true {
                latest = point
            }
        }
        return held ?? latest
    }

    /// The least-squares slope of the `cgm` readings of the 30 minutes before `instant`, when at
    /// least two span 10 minutes or more; otherwise of the `bgl` readings on the same test;
    /// otherwise nil (8.5). The slope is in mmol/L per minute, as one of the states of 8.6.
    public static func trend(_ points: [GlucosePoint], at instant: Date) -> Trend? {
        let now = milliseconds(instant)
        let window = points.filter {
            let time = milliseconds($0.time)
            return time >= now - trendWindow && time <= now
        }
        let slope = slope(window.filter { $0.provenance == .cgm }, now: now)
            ?? slope(window.filter { $0.provenance == .bgl }, now: now)
        return slope.map(trend(slope:))
    }

    /// The current reading at `instant` with the trend at `instant`, or nil with no reading: what
    /// every surface and the dose take (8.3).
    public static func currentGlucose(_ points: [GlucosePoint], holdWindow: TimeInterval, at instant: Date) -> CurrentGlucose? {
        current(points, holdWindow: holdWindow, at: instant).map { CurrentGlucose(point: $0, trend: trend(points, at: instant)) }
    }

    /// Low below the lower bound, high above the upper, in range otherwise (9.3).
    public static func status(_ mmol: Double, in range: TargetRange) -> GlucoseStatus {
        if mmol < range.lower { return .low }
        if mmol > range.upper { return .high }
        return .inRange
    }

    /// Whole milliseconds since 1970, floored, as `Records` stores a time; every time comparison
    /// in the rules is made in these. A whole millisecond can read as slightly less than itself in
    /// a `Date`, so a microsecond is added before flooring.
    public static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000 + 0.001).rounded(.down))
    }

    // MARK: Internal

    /// Ordinary least squares of mmol/L on minutes; nil for fewer than two readings or a span
    /// under 10 minutes.
    static func slope(_ points: [GlucosePoint], now: Int64) -> Double? {
        let times = points.map { milliseconds($0.time) }
        guard points.count >= 2, let first = times.min(), let last = times.max(), last - first >= trendSpan else {
            return nil
        }
        let xs = times.map { Double($0 - now) / 60_000 }
        let ys = points.map(\.mmol)
        let count = Double(points.count)
        let meanX = xs.reduce(0, +) / count
        let meanY = ys.reduce(0, +) / count
        var sxy = 0.0
        var sxx = 0.0
        for (x, y) in zip(xs, ys) {
            sxy += (x - meanX) * (y - meanY)
            sxx += (x - meanX) * (x - meanX)
        }
        return sxy / sxx
    }

    /// The state of 8.6 for a slope. A slope equal to a threshold is in the state above it; the
    /// allowance of 1e-9 absorbs the rounding of the fit, which can leave such a slope a few units
    /// in the last place below the threshold.
    static func trend(slope: Double) -> Trend {
        let magnitude = abs(slope) + 1e-9
        let rising = slope > 0
        switch magnitude {
        case ..<0.056: return .steady
        case ..<0.111: return rising ? .risingSlowly : .fallingSlowly
        case ..<0.166: return rising ? .rising : .falling
        default: return rising ? .risingFast : .fallingFast
        }
    }
}
