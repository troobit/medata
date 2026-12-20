import Foundation

/// What a surface draws for the current glucose: Home and every widget layout draw from this one
/// value (glucose 8.3, 10.1, 11.1). It carries the reading's time, and the surface draws the age
/// from it with the system's self-updating relative date text, so the age moves with no new value.
public struct GlucoseDisplay: Sendable, Equatable {
    /// The value to one decimal place, or `—` with no reading (10.3, 11.3).
    public let value: String
    /// `cgm` or `bgl` as stored (1.5); nil with no reading.
    public let provenance: String?
    /// When the reading was taken, for its age (8.4); nil with no reading.
    public let time: Date?
    /// The trend's SF Symbol name; nil with no reading or no trend (8.6).
    public let trendSymbol: String?
    /// What VoiceOver says for the arrow; nil with no reading or no trend.
    public let trendName: String?
    /// Read only to pick the value's colour (9.4, 9.6); nil with no reading.
    public let status: GlucoseStatus?

    public static let noReading = "—"

    public init(_ current: CurrentGlucose?, target: TargetRange) {
        guard let current else {
            value = Self.noReading
            provenance = nil
            time = nil
            trendSymbol = nil
            trendName = nil
            status = nil
            return
        }
        value = current.point.mmol.formatted(.number.precision(.fractionLength(1)).locale(Self.locale))
        provenance = current.point.provenance.rawValue
        time = current.point.time
        trendSymbol = current.trend.map(Self.symbol)
        trendName = current.trend.map(Self.name)
        status = GlucoseRules.status(current.point.mmol, in: target)
    }

    /// One SF Symbol per trend state, the same on every surface (glucose design, Trend symbols).
    public static func symbol(_ trend: Trend) -> String {
        switch trend {
        case .fallingFast: "arrow.down.to.line"
        case .falling: "arrow.down"
        case .fallingSlowly: "arrow.down.right"
        case .steady: "arrow.right"
        case .risingSlowly: "arrow.up.right"
        case .rising: "arrow.up"
        case .risingFast: "arrow.up.to.line"
        }
    }

    /// The trend state's name from the table of glucose 8.6, for VoiceOver; it is never drawn.
    public static func name(_ trend: Trend) -> String {
        switch trend {
        case .fallingFast: "Falling fast"
        case .falling: "Falling"
        case .fallingSlowly: "Falling slowly"
        case .steady: "Steady"
        case .risingSlowly: "Rising slowly"
        case .rising: "Rising"
        case .risingFast: "Rising fast"
        }
    }

    /// The locale Records writes values in, so a value reads the same on every surface.
    private static let locale = Locale(identifier: "en_IE")
}

/// The entries of a widget's timeline, so that with no new reading and without the app the
/// widget moves from a held `bgl` reading to a later `cgm` one and drops a trend that has become
/// absent (glucose 11.4).
public enum TimelinePlan {
    /// The settings the rules need, as the snapshot carries them.
    public struct Settings: Sendable, Equatable {
        public let holdWindowMinutes: Int
        public let target: TargetRange

        public init(holdWindowMinutes: Int, target: TargetRange) {
            self.holdWindowMinutes = holdWindowMinutes
            self.target = target
        }
    }

    public struct Entry: Sendable, Equatable {
        public let date: Date
        public let display: GlucoseDisplay
        /// The `cgm` readings of the 3 hours before `date`, for the chart layout; empty otherwise.
        public let chart: [GlucosePoint]
    }

    /// How long the rules can change with no new reading: the trend's 30-minute window, and the
    /// hold window, which is at most 30 minutes, both end within it.
    static let changeMinutes = 31
    /// The chart's span (glucose 11.1) and its step.
    static let chartMinutes = 180
    static let chartStep = 5

    /// An entry at `now`, then one at each following whole minute for 31 minutes where the display
    /// differs from the entry before. With `chart`, also one every 5 minutes for 3 hours, so the
    /// chart's readings move on.
    public static func entries(points: [GlucosePoint], settings: Settings, now: Date, chart: Bool) -> [Entry] {
        let hold = TimeInterval(settings.holdWindowMinutes * 60)
        func entry(at date: Date) -> Entry {
            Entry(
                date: date,
                display: GlucoseDisplay(GlucoseRules.currentGlucose(points, holdWindow: hold, at: date), target: settings.target),
                chart: chart ? points.filter { $0.provenance == .cgm && $0.time >= date.addingTimeInterval(-3 * 3600) && $0.time <= date } : []
            )
        }
        let minuteStart = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60)
        func minute(_ count: Int) -> Date { minuteStart.addingTimeInterval(Double(count * 60)) }
        let chartDates = chart ? Set(stride(from: chartStep, through: chartMinutes, by: chartStep).map(minute)) : []
        let dates = Set((1...changeMinutes).map(minute)).union(chartDates).sorted()

        var entries = [entry(at: now)]
        for date in dates {
            let next = entry(at: date)
            if chartDates.contains(date) || next.display != entries[entries.count - 1].display {
                entries.append(next)
            }
        }
        return entries
    }
}
