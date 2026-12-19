import Foundation
import GRDB

extension Calendar {
    /// The only calendar Records uses: Gregorian, `en_IE`, weeks from Monday, in `zone`. A device's
    /// region cannot move the first day of the week, and a clock-change day is 23 or 25 hours (1.6).
    public static func medata(zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_IE")
        calendar.timeZone = zone
        calendar.firstWeekday = 2
        return calendar
    }

    /// The local day holding `date`, from midnight to the next midnight (1.6).
    func day(containing date: Date) -> DateInterval {
        // A Gregorian calendar always has a day around any date.
        dateInterval(of: .day, for: date)!
    }
}

/// One local day of the timeline: its listed events and readings, each oldest first (records
/// design, Timeline).
public struct TimelineDay: Equatable, Sendable {
    public let interval: DateInterval
    public let records: [Event]
    public let readings: [Reading]
}

/// Two or more `cgm` readings of one day with no other listed record between them (9.3).
public struct Run: Equatable, Sendable {
    /// The readings' `seq`s, oldest first.
    public let seqs: [Int64]
    /// The oldest reading's time.
    public let first: Date
    /// The newest reading's time.
    public let last: Date
    /// True while any of its readings is in the opened set (9.4).
    public let isOpen: Bool

    public var count: Int { seqs.count }
}

/// One row of the Records timeline (9.1, 9.3, 9.4).
public enum TimelineRow: Identifiable, Equatable, Sendable {
    case record(Event)
    /// A lone `cgm` reading, a `bgl` reading, or a reading listed under an open run.
    case reading(Reading, inRun: Bool)
    case run(Run)

    /// A row is known by its table and `seq`; a run by its oldest reading's `seq`, which does not
    /// change as newer readings join it (9.5).
    public enum ID: Hashable, Sendable {
        case event(Int64), reading(Int64), run(Int64)
    }

    public var id: ID {
        switch self {
        case .record(let event): .event(event.seq)
        case .reading(let reading, _): .reading(reading.seq)
        case .run(let run): .run(run.seqs[0])
        }
    }
}

public enum Timeline {
    /// The day's rows, newest first. Each maximal stretch of two or more consecutive `cgm`
    /// readings is a run, listed with its readings under it while it is open; a lone `cgm` reading
    /// and every `bgl` reading are rows of their own, and any other row ends a run (9.3, 9.4).
    public static func rows(_ day: TimelineDay, opened: Set<Int64>) -> [TimelineRow] {
        var rows: [TimelineRow] = []
        var stretch: [Reading] = []                     // consecutive cgm readings, newest first

        func endStretch() {
            if stretch.count == 1 {
                rows.append(.reading(stretch[0], inRun: false))
            } else if stretch.count > 1 {
                let isOpen = stretch.contains { opened.contains($0.seq) }
                let seqs = stretch.reversed().map(\.seq)
                rows.append(.run(Run(seqs: seqs, first: stretch[stretch.count - 1].time, last: stretch[0].time, isOpen: isOpen)))
                if isOpen {
                    rows += stretch.map { .reading($0, inRun: true) }
                }
            }
            stretch = []
        }

        for item in merged(day) {
            switch item {
            case .reading(let reading) where reading.stream == .cgm:
                stretch.append(reading)
            case .reading(let reading):
                endStretch()
                rows.append(.reading(reading, inRun: false))
            case .event(let event):
                endStretch()
                rows.append(.record(event))
            }
        }
        endStretch()
        return rows
    }

    private enum Item {
        case event(Event)
        case reading(Reading)

        /// Newest first by time; at one instant events above readings, each table by `seq`, so
        /// records at one time are always in the same order (9.1).
        var key: (time: Date, table: Int, seq: Int64) {
            switch self {
            case .event(let event): (event.time, 1, event.seq)
            case .reading(let reading): (reading.time, 0, reading.seq)
            }
        }
    }

    private static func merged(_ day: TimelineDay) -> [Item] {
        (day.records.map(Item.event) + day.readings.map(Item.reading)).sorted { $0.key > $1.key }
    }
}

extension EventLog {
    /// The latest time before `before` of any record in `streams`: one indexed seek per stream, so
    /// paging never reads a day with nothing listed (records design, Timeline).
    public func latestListedTime(before: Date, streams: Set<RecordStream>, in db: Database) throws -> Date? {
        var latest: Int64?
        for stream in streams {
            let sql = stream.isReading ? Self.latestReadingTimeSQL : Self.latestEventTimeSQL
            if let time = try Int64.fetchOne(db, sql: sql, arguments: [stream.rawValue, before.milliseconds]) {
                latest = max(latest ?? time, time)
            }
        }
        return latest.map(Date.init(milliseconds:))
    }

    /// The local day of `calendar` holding `containing`, with the events and readings of
    /// `streams` in it. Call it inside one read, so both tables are read at one snapshot.
    public func timelineDay(containing: Date, streams: Set<RecordStream>, calendar: Calendar, in db: Database) throws -> TimelineDay {
        let interval = calendar.day(containing: containing)
        let start = interval.start.milliseconds
        let end = interval.end.milliseconds
        var records: [Event] = []
        var readings: [Reading] = []
        for stream in streams {
            let arguments: StatementArguments = [stream.rawValue, start, end]
            if stream.isReading {
                readings += try Row.fetchAll(db, sql: Self.dayReadingsSQL, arguments: arguments).map(Reading.init(row:))
            } else {
                records += try Row.fetchAll(db, sql: Self.dayEventsSQL, arguments: arguments).map(Event.init(row:))
            }
        }
        return TimelineDay(
            interval: interval,
            records: records.sorted { ($0.time, $0.seq) < ($1.time, $1.seq) },
            readings: readings.sorted { ($0.time, $0.seq) < ($1.time, $1.seq) }
        )
    }

    /// Day pages before `before`, newest first, found by seeking each stream's latest time before
    /// the oldest day read so far (records design, Timeline: Paging): every day down to `stop` where
    /// it is given, else until they hold `rows` rows. `ended` is true when no older day holds a
    /// record of `streams`. Call it inside one read, so every page is read at one snapshot.
    public func timelineDays(
        before: Date, stop: Date?, rows: Int?, streams: Set<RecordStream>, calendar: Calendar, opened: Set<Int64>, in db: Database
    ) throws -> (days: [TimelineDay], ended: Bool) {
        var days: [TimelineDay] = []
        var count = 0
        var before = before
        while true {
            guard let time = try latestListedTime(before: before, streams: streams, in: db) else { return (days, true) }
            if let stop, time < stop { return (days, false) }
            let day = try timelineDay(containing: time, streams: streams, calendar: calendar, in: db)
            days.append(day)
            before = day.interval.start
            count += Timeline.rows(day, opened: opened).count
            if let rows, count >= rows { return (days, false) }
        }
    }

    // One statement per stream, so each is answered in index order with no temporary b-tree.
    static let latestEventTimeSQL = "SELECT time FROM event WHERE type = ? AND time < ? ORDER BY time DESC LIMIT 1"
    static let latestReadingTimeSQL = "SELECT time FROM reading WHERE kind = ? AND time < ? ORDER BY time DESC LIMIT 1"
    static let dayEventsSQL = "SELECT \(eventColumns) FROM event WHERE type = ? AND time >= ? AND time < ? ORDER BY time, seq"
    /// Every column, so a `bgl` row knows its mark (8.1); at most 1,440 lookups by `seq` a day.
    static let dayReadingsSQL = "SELECT \(readingColumns) FROM reading WHERE kind = ? AND time >= ? AND time < ? ORDER BY time, seq"
}

extension RecordStream {
    /// `bgl` and `cgm` are kinds of reading; every other stream is an event type.
    public var isReading: Bool {
        self == .bgl || self == .cgm
    }
}
