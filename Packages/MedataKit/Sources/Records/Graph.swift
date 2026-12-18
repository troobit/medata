import Foundation
import GRDB

/// One glucose reading as the Graph plots it.
public struct GraphPoint: Equatable, Sendable {
    public let time: Date
    /// mmol/L.
    public let value: Double

    public init(time: Date, value: Double) {
        self.time = time
        self.value = value
    }
}

/// Every reading and record of one period, as stored: nothing totalled, averaged or sampled (11.1).
/// Each array is oldest first.
public struct GraphData: Equatable, Sendable {
    /// A meal or an intake; `grams` is nil for a meal with no carbohydrate total.
    public struct Carbs: Equatable, Sendable {
        public let id: UUID
        public let time: Date
        public let grams: Double?
    }

    public struct Dose: Equatable, Sendable {
        public let time: Date
        public let units: Double?
        /// `bolus` or `basal`.
        public let kind: String?
    }

    /// `time` is when the activity ended; `minutes` is nil where no duration was recorded.
    public struct Activity: Equatable, Sendable {
        public let time: Date
        public let minutes: Double?
    }

    public var cgm: [GraphPoint]
    public var bgl: [GraphPoint]
    public var carbs: [Carbs]
    public var insulin: [Dose]
    /// Every activity whose span can meet the period, including one that ends after it.
    public var activities: [Activity]
    /// The period's meals, intakes and doses, newest first, where the Day list was asked for (11.12).
    public var dayList: [Event]

    public init(
        cgm: [GraphPoint] = [], bgl: [GraphPoint] = [], carbs: [Carbs] = [], insulin: [Dose] = [], activities: [Activity] = [],
        dayList: [Event] = []
    ) {
        self.cgm = cgm
        self.bgl = bgl
        self.carbs = carbs
        self.insulin = insulin
        self.activities = activities
        self.dayList = dayList
    }
}

/// The glucose axis of the Graph's options (11.8).
public enum GlucoseAxis: Equatable, Sendable {
    /// The greater of the highest reading and the target's upper bound, rounded up to an even whole
    /// number.
    case automatic
    /// A maximum from 8 to 25 mmol/L; a reading above it plots at the top edge (11.9).
    case fixed(Double)
}

/// What the Graph draws for one period, built once per change of period, axis or data so the view
/// reads stored arrays only (11.14).
public enum GraphSeries {
    /// Consecutive `cgm` readings further apart than this are not joined (11.2).
    public static let gap: TimeInterval = 15 * 60
    /// The automatic axis with no reading and no target range: the upper bound of glucose's default
    /// target range, so the chart is the same before glucose supplies a range as after.
    static let emptyGlucoseMaximum = 10.0
    /// The grams axis never ends below this (11.4).
    static let minimumGramsMaximum = 50.0

    /// One carbohydrate bar (11.4).
    public struct Bar: Identifiable, Equatable, Sendable {
        /// The meal's or intake's event id.
        public let id: UUID
        public let time: Date
        public let grams: Double
    }

    public struct Output: Equatable, Sendable {
        /// The `cgm` line's segments, oldest first; a segment of one reading is a point (11.2).
        public var cgm: [[GraphPoint]]
        /// Markers, joined by a dashed line where `bglLine` (11.3).
        public var bgl: [GraphPoint]
        public var bars: [Bar]
        public var insulin: [GraphData.Dose]
        /// Activity spans cut at the period's edges (11.6).
        public var activitySpans: [DateInterval]
        /// Activities with no duration, at their time (11.6).
        public var activityMarkers: [Date]
        public var glucoseMaximum: Double
        public var gramsMaximum: Double
        public var target: ClosedRange<Double>?

        public var bglLine: Bool { bgl.count >= 2 }
        /// False while the period holds no glucose reading (11.11).
        public var hasGlucose: Bool { !cgm.isEmpty || !bgl.isEmpty }
    }

    /// The series of `data` for `period`. `target` is glucose's target range, nil until glucose
    /// supplies one; it counts towards the automatic axis whether or not its band is shown.
    public static func build(_ data: GraphData, period: Period, axis: GlucoseAxis, target: ClosedRange<Double>?) -> Output {
        let glucoseMaximum = switch axis {
        case .fixed(let maximum): maximum
        case .automatic: automaticMaximum(highest: (data.cgm + data.bgl).map(\.value).max(), target: target)
        }
        let clamp: (GraphPoint) -> GraphPoint = switch axis {
        case .fixed(let maximum): { GraphPoint(time: $0.time, value: min($0.value, maximum)) }
        case .automatic: { $0 }
        }
        let bars = data.carbs.compactMap { carbs in carbs.grams.map { Bar(id: carbs.id, time: carbs.time, grams: $0) } }
        let tallest = bars.map(\.grams).max() ?? 0
        return Output(
            cgm: segments(data.cgm.map(clamp)),
            bgl: data.bgl.map(clamp),
            bars: bars,
            insulin: data.insulin,
            activitySpans: data.activities.compactMap { activity in
                activity.minutes.flatMap { span(ending: activity.time, minutes: $0, in: period.interval) }
            },
            activityMarkers: data.activities.filter { $0.minutes == nil && period.isCurrent(at: $0.time) }.map(\.time),
            glucoseMaximum: glucoseMaximum,
            gramsMaximum: max(minimumGramsMaximum, (tallest / 10).rounded(.up) * 10),
            target: target
        )
    }

    /// Splits the readings wherever the gap to the previous one exceeds `gap` (11.2).
    static func segments(_ readings: [GraphPoint]) -> [[GraphPoint]] {
        var segments: [[GraphPoint]] = []
        var current: [GraphPoint] = []
        for reading in readings {
            if let last = current.last, reading.time.timeIntervalSince(last.time) > gap {
                segments.append(current)
                current = []
            }
            current.append(reading)
        }
        if !current.isEmpty {
            segments.append(current)
        }
        return segments
    }

    private static func automaticMaximum(highest: Double?, target: ClosedRange<Double>?) -> Double {
        guard let top = [highest, target?.upperBound].compactMap(\.self).max() else { return emptyGlucoseMaximum }
        return (top / 2).rounded(.up) * 2
    }

    /// The activity's span, `minutes` long and ending at `ending`, cut at the period's edges; nil
    /// when nothing of it is inside.
    private static func span(ending: Date, minutes: Double, in period: DateInterval) -> DateInterval? {
        let start = max(ending - minutes * 60, period.start)
        let end = min(ending, period.end)
        return end > start ? DateInterval(start: start, end: end) : nil
    }
}

extension EventLog {
    /// Everything the Graph charts in `period`, in one snapshot when called inside one read: every
    /// `cgm` and `bgl` reading, the meals and intakes, the doses, and the activities that can meet
    /// the period, with the Day list where `withDayList` (records design, Graph).
    public func graphData(for period: Period, withDayList: Bool, in db: Database) throws -> GraphData {
        let start = period.interval.start.milliseconds
        let end = period.interval.end.milliseconds
        var data = GraphData()
        data.cgm = try Self.points("cgm", from: start, to: end, in: db)
        data.bgl = try Self.points("bgl", from: start, to: end, in: db)
        data.carbs = try Row.fetchAll(db, sql: Self.graphCarbsSQL, arguments: [start, end]).map { row in
            GraphData.Carbs(id: try Self.uuid(row["id"]), time: Date(milliseconds: row["time"]), grams: row["value"])
        }
        data.insulin = try Row.fetchAll(db, sql: Self.graphInsulinSQL, arguments: [start, end]).map { row in
            GraphData.Dose(time: Date(milliseconds: row["time"]), units: row["value"], kind: row["kind"])
        }
        // An activity's time is its end and it lasts at most 999 minutes, so one that ends after the
        // period and began inside it has a time before the period's end plus 999 minutes (11.6).
        data.activities = try Row.fetchAll(db, sql: Self.graphActivitySQL, arguments: [start, end + Self.longestActivity]).map { row in
            GraphData.Activity(time: Date(milliseconds: row["time"]), minutes: row["value"])
        }
        if withDayList {
            data.dayList = try [EventType.meal, .intake, .insulin].flatMap { type in
                try Row.fetchAll(db, sql: Self.dayEventsSQL, arguments: [type.rawValue, start, end]).map(Event.init(row:))
            }.sorted { ($0.time, $0.seq) > ($1.time, $1.seq) }
        }
        return data
    }

    /// Every reading of `kind` in `[start, end)`, read from `reading_kind_time` alone through a
    /// cursor, so a month's 45,000 readings are not copied into rows first (11.14).
    private static func points(_ kind: String, from start: Int64, to end: Int64, in db: Database) throws -> [GraphPoint] {
        var points: [GraphPoint] = []
        let rows = try Row.fetchCursor(db, sql: graphReadingsSQL, arguments: [kind, start, end])
        while let row = try rows.next() {
            points.append(GraphPoint(time: Date(milliseconds: row[0]), value: row[1]))
        }
        return points
    }

    private static func uuid(_ text: String) throws -> UUID {
        guard let uuid = UUID(uuidString: text) else {
            throw DatabaseError(resultCode: .SQLITE_MISMATCH, message: "event.id is not a UUID: \(text)")
        }
        return uuid
    }

    /// 999 minutes in milliseconds: the longest activity hand entry accepts (7.1).
    static let longestActivity: Int64 = 999 * 60_000

    static let graphReadingsSQL = "SELECT time, value FROM reading WHERE kind = ? AND time >= ? AND time < ? ORDER BY time, seq"
    /// A month holds a few hundred meals and intakes, so one statement sorting both is cheap.
    static let graphCarbsSQL = "SELECT id, time, value FROM event WHERE type IN ('meal', 'intake') AND time >= ? AND time < ? ORDER BY time, seq"
    static let graphInsulinSQL = "SELECT time, value, kind FROM event WHERE type = 'insulin' AND time >= ? AND time < ? ORDER BY time, seq"
    static let graphActivitySQL = "SELECT time, value FROM event WHERE type = 'activity' AND time >= ? AND time < ? ORDER BY time, seq"
}
