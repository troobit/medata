import Foundation

/// What a surface draws for the current glucose (glucose design, Shared types). Home and every
/// widget layout draw from this one value, so they show the same thing (8.3, 10.1, 11.1).
public struct GlucoseDisplay: Sendable, Equatable {
    /// Shown in place of the value while no reading is stored, with nothing else (10.3, 11.3).
    public static let noReading = "—"

    /// The value to one decimal place, or `—`.
    public let value: String
    /// `cgm` or `bgl`, as stored (1.5).
    public let provenance: String?
    /// When the reading was taken. The surface draws the age from it, so the age moves without a
    /// new display (8.4, 11.4).
    public let time: Date?
    /// Nil when the trend is absent (8.6).
    public let trend: Trend?
    /// Decides the value's colour and nothing else (9.4, 9.6).
    public let status: GlucoseStatus?

    public init(_ current: CurrentGlucose?, target: TargetRange) {
        guard let current else {
            value = Self.noReading
            provenance = nil
            time = nil
            trend = nil
            status = nil
            return
        }
        value = String(format: "%.1f", current.point.mmol)
        provenance = current.point.provenance.rawValue
        time = current.point.time
        trend = current.trend
        status = GlucoseRules.status(current.point.mmol, in: target)
    }

    /// The SF Symbol of the trend; nil when the trend is absent.
    public var trendSymbol: String? { trend.map(Self.symbol(for:)) }

    /// What VoiceOver reads for the trend arrow, which has no words of its own: the state's name in 8.6.
    public var trendName: String? { trend.map(Self.name(for:)) }

    public static func name(for trend: Trend) -> String {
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

    /// The one table of trend symbols, the same on Home, Glucose settings and the widgets (8.6).
    public static func symbol(for trend: Trend) -> String {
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
}

/// The entries of a widget's timeline (glucose design, Widgets; 11.4). With no new reading and
/// without the app, a widget moves from a `bgl` reading to a later `cgm` one when the hold window
/// ends, and loses its arrow when the trend becomes absent, because an entry is planned for each.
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
        /// For the chart layout, the `cgm` points of the 3 hours before `date`, oldest first;
        /// empty otherwise.
        public let chart: [GlucosePoint]
    }

    /// Nothing the rules give can change later than this after `now` with no new reading: the hold
    /// window is at most 30 minutes and the trend's window is 30.
    static let horizon: TimeInterval = 31 * 60
    static let chartStep: TimeInterval = 5 * 60
    static let chartSpan: TimeInterval = 3 * 60 * 60

    /// An entry at `now`, and one at each following whole minute of the next 31 where the rules
    /// give something different from the entry before. With `chart`, also one every 5 minutes for
    /// 3 hours, so the line moves on.
    public static func entries(points: [GlucosePoint], settings: Settings, now: Date, chart: Bool) -> [Entry] {
        let holdWindow = TimeInterval(settings.holdWindowMinutes * 60)
        func display(at date: Date) -> GlucoseDisplay {
            GlucoseDisplay(GlucoseRules.currentGlucose(points, holdWindow: holdWindow, at: date), target: settings.target)
        }
        let line = chart ? points.filter { $0.provenance == .cgm }.sorted { $0.time < $1.time } : []
        func entry(at date: Date, _ display: GlucoseDisplay) -> Entry {
            Entry(date: date, display: display, chart: line.filter { $0.time <= date && $0.time >= date - chartSpan })
        }

        var showing = display(at: now)
        var entries = [entry(at: now, showing)]
        let chartDates = chart ? Set((1...Int(chartSpan / chartStep)).map { now + Double($0) * chartStep }) : []
        // Whole minutes after `now`, then the chart's dates that are not among them, in order.
        var minute = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60 + 60)
        var dates: [Date] = []
        while minute <= now + horizon {
            dates.append(minute)
            minute += 60
        }
        dates = Set(dates).union(chartDates).sorted()
        for date in dates {
            let next = display(at: date)
            if next != showing || chartDates.contains(date) {
                entries.append(entry(at: date, next))
                showing = next
            }
        }
        return entries
    }
}
