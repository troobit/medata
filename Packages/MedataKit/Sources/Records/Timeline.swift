import Foundation
import GRDB

extension Calendar {
    /// The only calendar Records uses: Gregorian, `en_IE`, weeks from Monday, in `zone`. A day is
    /// local midnight to the next, so a clock-change day is 23 or 25 hours long (records 1.6).
    public static func medata(zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_IE")
        calendar.firstWeekday = 2
        calendar.timeZone = zone
        return calendar
    }
}

/// One local day of the timeline: its listed events and readings, each newest first.
public struct TimelineDay: Equatable, Sendable {
    public let interval: DateInterval
    public let records: [Event]
    public let readings: [Reading]
}

/// Two or more `cgm` readings of one day with no other listed record between them (records 9.3).
public struct Run: Identifiable, Equatable, Sendable {
    /// The `seq`s of its readings, newest first.
    public let seqs: [Int64]
    /// The time of its oldest reading.
    public let first: Date
    /// The time of its newest reading.
    public let last: Date
    public let isOpen: Bool

    public var count: Int { seqs.count }
    /// The `seq` of its oldest reading, which stays the same as newer readings join.
    public var id: Int64 { seqs[seqs.count - 1] }
}

public enum TimelineRow: Identifiable, Equatable, Sendable {
    case record(Event)
    /// A `bgl` reading, a lone `cgm` reading, or with `inRun` one listed under an open run.
    case reading(Reading, inRun: Bool)
    case run(Run)

    /// A row is identified by its table and `seq`; a run by its oldest reading's.
    public enum ID: Hashable, Sendable {
        case event(Int64)
        case reading(Int64)
        case run(Int64)
    }

    public var id: ID {
        switch self {
        case .record(let event): .event(event.seq)
        case .reading(let reading, _): .reading(reading.seq)
        case .run(let run): .run(run.id)
        }
    }
}

extension RecordStream {
    /// Whether records of this stream are rows of `reading`; every other stream is an event type.
    public var isReading: Bool { self == .bgl || self == .cgm }
}

extension EventLog {
    static let latestEventTimeSQL = "SELECT time FROM event WHERE type = ? AND time < ? ORDER BY time DESC LIMIT 1"
    static let latestReadingTimeSQL = "SELECT time FROM reading WHERE kind = ? AND time < ? ORDER BY time DESC LIMIT 1"
    static let dayEventsSQL = "SELECT * FROM event WHERE type = ? AND time >= ? AND time < ? ORDER BY time DESC, seq DESC"
    static let dayReadingsSQL = "SELECT * FROM reading WHERE kind = ? AND time >= ? AND time < ? ORDER BY time DESC, seq DESC"

    /// The time of the newest record of `streams` with `time < before`, by one index seek per
    /// stream (records 9.8). The timeline pages with it, so a day with nothing listed is never read.
    public func latestListedTime(before: Date, streams: Set<RecordStream>, in db: Database) throws -> Date? {
        try streams.compactMap { stream in
            try Int64.fetchOne(
                db,
                sql: stream.isReading ? Self.latestReadingTimeSQL : Self.latestEventTimeSQL,
                arguments: [stream.rawValue, before.milliseconds]
            )
        }.max().map(Date.init(milliseconds:))
    }

    /// The local day holding `containing`, with its records of `streams`. Each stream is read in
    /// order from its index and the streams are merged here, so no read sorts (records 9.8).
    public func timelineDay(
        containing: Date, streams: Set<RecordStream>, calendar: Calendar, in db: Database
    ) throws -> TimelineDay {
        let start = calendar.startOfDay(for: containing)
        // A day's length is not fixed (1.6); a calendar that cannot name the next day does not exist.
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start + 86_400
        let bounds = [start.milliseconds, end.milliseconds]
        var records: [Event] = []
        var readings: [Reading] = []
        for stream in streams {
            let arguments = StatementArguments([stream.rawValue]) + StatementArguments(bounds)
            if stream.isReading {
                readings += try Row.fetchAll(db, sql: Self.dayReadingsSQL, arguments: arguments).map(Reading.init(row:))
            } else {
                records += try Row.fetchAll(db, sql: Self.dayEventsSQL, arguments: arguments).map(Event.init(row:))
            }
        }
        return TimelineDay(
            interval: DateInterval(start: start, end: end),
            records: records.sorted { ($0.time, $0.seq) > ($1.time, $1.seq) },
            readings: readings.sorted { ($0.time, $0.seq) > ($1.time, $1.seq) }
        )
    }

    /// Day pages before `before`, newest first, each found by seeking the latest listed time
    /// before the oldest page read so far: every day holding a record at or after `stop` where it
    /// is given, else days until their rows (with `opened`) number `rows`. `ended` is true when no
    /// older day holds a record of `streams`. The Records page and the 9.8 size test both page
    /// through this; call it inside one read, so every page is of one snapshot.
    public func timelineDays(
        before: Date, stop: Date?, rows: Int?, streams: Set<RecordStream>, calendar: Calendar, opened: Set<Int64>,
        in db: Database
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
            if let rows {
                count += Timeline.rows(day, opened: opened).count
                if count >= rows { return (days, false) }
            }
        }
    }
}

public enum Timeline {
    /// A day's rows, newest first; at one instant events come before readings, each in `seq`
    /// order (records 9.1). Each stretch of two or more `cgm` readings is a run, open while any
    /// of its readings is in `opened` and then followed by its readings (9.3, 9.4).
    public static func rows(_ day: TimelineDay, opened: Set<Int64>) -> [TimelineRow] {
        var rows: [TimelineRow] = []
        var stretch: [Reading] = []

        func endStretch() {
            defer { stretch = [] }
            guard stretch.count > 1, let newest = stretch.first, let oldest = stretch.last else {
                rows += stretch.map { .reading($0, inRun: false) }
                return
            }
            let isOpen = stretch.contains { opened.contains($0.seq) }
            rows.append(.run(Run(seqs: stretch.map(\.seq), first: oldest.time, last: newest.time, isOpen: isOpen)))
            if isOpen {
                rows += stretch.map { .reading($0, inRun: true) }
            }
        }

        var records = day.records[...]
        for reading in day.readings {
            while let record = records.first, record.time >= reading.time {
                endStretch()
                rows.append(.record(record))
                records.removeFirst()
            }
            if reading.stream == .cgm {
                stretch.append(reading)
            } else {
                endStretch()
                rows.append(.reading(reading, inRun: false))
            }
        }
        endStretch()
        rows += records.map { .record($0) }
        return rows
    }
}
