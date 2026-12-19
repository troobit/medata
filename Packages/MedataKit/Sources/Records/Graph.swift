import Foundation
import GRDB

/// What the Graph reads for one period: every reading and record in it, each at its own time and
/// value (records 11.1). Each array is oldest first.
public struct GraphData: Equatable, Sendable {
    /// One glucose reading, in mmol/L.
    public struct Point: Equatable, Sendable {
        public let time: Date
        public let value: Double
    }

    /// A meal or an intake. `value` is its carbohydrate total in grams, nil for a meal with none.
    public struct Carbohydrate: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let time: Date
        public let value: Double?
    }

    public struct Dose: Equatable, Sendable {
        public let time: Date
        /// Nil for a dose stored with no value, which is drawn without a units label.
        public let units: Double?
        /// `bolus` or `basal`.
        public let kind: String?
    }

    /// An activity, which ended at `time` (7.4); `minutes` is nil where no duration was recorded.
    public struct Activity: Equatable, Sendable {
        public let time: Date
        public let minutes: Double?
    }

    public var cgm: [Point] = []
    public var bgl: [Point] = []
    public var carbohydrates: [Carbohydrate] = []
    public var insulin: [Dose] = []
    /// Includes an activity that began in the period and ended after it.
    public var activities: [Activity] = []
    /// The period's meals, intakes and doses, newest first; empty unless asked for (11.12).
    public var dayList: [Event] = []
}

/// The glucose axis of the Graph (records 11.8).
public enum GlucoseAxis: Equatable, Sendable {
    /// Reaches the highest reading or the target's upper bound.
    case automatic
    /// Ends at this many mmol/L.
    case fixed(Double)
}

extension EventLog {
    /// The longest an activity can last, in minutes (7.1).
    public static let longestActivity = Double(HandEntry.minutes.upperBound)

    /// Answered from `reading_kind_time` alone, with no table lookup (records 11.14).
    static let graphReadingsSQL = "SELECT time, value FROM reading WHERE kind = ? AND time >= ? AND time < ? ORDER BY time, seq"
    static let graphEventsSQL = "SELECT id, time, value, kind FROM event WHERE type = ? AND time >= ? AND time < ? ORDER BY time, seq"

    /// Everything the Graph plots for `period`, read in the caller's snapshot. Every reading is
    /// returned: no query aggregates or samples (records 11.1).
    public func graphData(for period: Period, withDayList: Bool, in db: Database) throws -> GraphData {
        let (start, end) = (period.interval.start, period.interval.end)

        func readings(_ stream: RecordStream) throws -> [GraphData.Point] {
            try Row.fetchAll(db, sql: Self.graphReadingsSQL, arguments: [stream.rawValue, start.milliseconds, end.milliseconds])
                .map { GraphData.Point(time: Date(milliseconds: $0["time"]), value: $0["value"]) }
        }
        func events(_ type: EventType, to end: Date = end) throws -> [Row] {
            try Row.fetchAll(db, sql: Self.graphEventsSQL, arguments: [type.rawValue, start.milliseconds, end.milliseconds])
        }

        let carbohydrates = try (events(.meal) + events(.intake)).compactMap { row in
            UUID(uuidString: row["id"]).map { GraphData.Carbohydrate(id: $0, time: Date(milliseconds: row["time"]), value: row["value"]) }
        }
        return GraphData(
            cgm: try readings(.cgm),
            bgl: try readings(.bgl),
            carbohydrates: carbohydrates.sorted { $0.time < $1.time },
            insulin: try events(.insulin).map {
                GraphData.Dose(time: Date(milliseconds: $0["time"]), units: $0["value"], kind: $0["kind"])
            },
            // An activity's time is its end, so one that reaches into the period may end after it.
            activities: try events(.activity, to: end + Self.longestActivity * 60).map {
                GraphData.Activity(time: Date(milliseconds: $0["time"]), minutes: $0["value"])
            },
            dayList: withDayList ? try self.events(in: [.meal, .intake, .insulin], from: start, to: end, in: db).reversed() : []
        )
    }
}

/// Turns a period's data into what the Graph draws (records design, Graph). Nothing is totalled,
/// averaged, smoothed or thinned: the output holds one element for each reading and record.
public enum GraphSeries {
    /// `cgm` readings further apart than this are not joined (11.2).
    public static let longestJoin: TimeInterval = 15 * 60

    public struct Bar: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let time: Date
        public let grams: Double
    }

    public struct Output: Equatable, Sendable {
        /// The `cgm` line's segments, each oldest first. A segment of one reading is a point (11.2).
        public var cgm: [[GraphData.Point]] = []
        /// The `bgl` markers, oldest first (11.3).
        public var bgl: [GraphData.Point] = []
        /// Whether the markers are joined by their dashed line: only with two or more.
        public var joinsBgl = false
        /// One bar for each meal and intake that has a carbohydrate total (11.4).
        public var bars: [Bar] = []
        /// The top of the grams axis.
        public var gramsMaximum = 50.0
        public var insulin: [GraphData.Dose] = []
        /// Each activity with a duration, cut at the period's edges (11.6).
        public var activitySpans: [DateInterval] = []
        /// The time of each activity with no duration.
        public var activityMarkers: [Date] = []
        public var target: ClosedRange<Double>?
        /// The top of the glucose axis, in mmol/L.
        public var glucoseMaximum = 2.0
        /// False while the period holds no glucose reading (11.11).
        public var hasGlucose = false

        /// What shows before a period has been read: nothing.
        public init() {}
    }

    /// `target` is glucose's target range, nil while the app has none to give.
    public static func build(
        _ data: GraphData, period: Period, axis: GlucoseAxis, target: ClosedRange<Double>?
    ) -> Output {
        var output = Output()
        output.target = target
        output.hasGlucose = !data.cgm.isEmpty || !data.bgl.isEmpty

        switch axis {
        case .automatic:
            // The greater of the highest reading and the target's upper bound, rounded up to the
            // next even whole number; 2 where there is neither.
            let highest = (data.cgm + data.bgl).map(\.value).max() ?? 0
            output.glucoseMaximum = max(2, (max(highest, target?.upperBound ?? 0) / 2).rounded(.up) * 2)
        case .fixed(let maximum):
            output.glucoseMaximum = maximum
        }
        let top = axis == .automatic ? Double.infinity : output.glucoseMaximum
        func plotted(_ point: GraphData.Point) -> GraphData.Point {
            point.value > top ? GraphData.Point(time: point.time, value: top) : point
        }

        for reading in data.cgm {
            if let previous = output.cgm.last?.last, reading.time.timeIntervalSince(previous.time) <= longestJoin {
                output.cgm[output.cgm.count - 1].append(plotted(reading))
            } else {
                output.cgm.append([plotted(reading)])
            }
        }
        output.bgl = data.bgl.map(plotted)
        output.joinsBgl = data.bgl.count > 1

        output.bars = data.carbohydrates.compactMap { item in
            item.value.map { Bar(id: item.id, time: item.time, grams: $0) }
        }
        output.gramsMaximum = max(50, ((output.bars.map(\.grams).max() ?? 0) / 10).rounded(.up) * 10)
        output.insulin = data.insulin

        let (start, end) = (period.interval.start, period.interval.end)
        for activity in data.activities {
            if let minutes = activity.minutes {
                let from = max(activity.time - minutes * 60, start)
                let to = min(activity.time, end)
                if from < to {
                    output.activitySpans.append(DateInterval(start: from, end: to))
                }
            } else if period.interval.start <= activity.time && activity.time < end {
                output.activityMarkers.append(activity.time)
            }
        }
        return output
    }
}
