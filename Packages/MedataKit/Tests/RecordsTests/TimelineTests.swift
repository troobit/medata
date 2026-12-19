import Foundation
import GRDB
import Testing
@testable import Records

/// Day pages, paging and runs (records 1.6, 9.1, 9.3, 9.4, 9.8).
struct TimelineTests {
    private static let all: Set<RecordStream> = [.meal, .intake, .insulin, .bgl, .cgm, .activity]
    private static let dublin = Calendar.medata(zone: TimeZone(identifier: "Europe/Dublin")!)
    private static let utc = Calendar.medata(zone: TimeZone(identifier: "UTC")!)

    private let records: RecordsDatabase
    private var log: EventLog { records.log }

    init() throws {
        records = try RecordsDatabase()
    }

    // MARK: Calendar (1.6)

    @Test func theCalendarIsGregorianAndStartsItsWeekOnMonday() {
        let calendar = Self.dublin
        #expect(calendar.identifier == .gregorian)
        #expect(calendar.firstWeekday == 2)
        #expect(calendar.locale?.identifier == "en_IE")
        #expect(calendar.timeZone.identifier == "Europe/Dublin")
    }

    // MARK: Day pages (9.1)

    @Test func aDayPageHoldsTheLocalDaysRecordsNewestFirst() throws {
        // `base` is 08:00 UTC on 15 January 2027; the day in UTC is 00:00 to 00:00.
        let midnight = base - 8 * 3600
        try records.insert(draft(.intake, at: midnight - 1, value: 1))
        try records.insert(draft(.intake, at: midnight, value: 2))
        try records.insert(draft(.insulin, at: base, value: 3))
        try records.insert(draft(.meal, at: midnight + 86_399, value: 4))
        try records.insert(draft(.activity, at: midnight + 86_400, value: 5))
        try records.insert([reading("bgl", at: base + 60), reading(at: base + 120), reading(at: midnight + 86_400)])

        let day = try day(base, calendar: Self.utc)

        #expect(day.interval == DateInterval(start: midnight, duration: 86_400))
        #expect(day.records.map(\.value) == [4, 3, 2])
        #expect(day.readings.map(\.time) == [base + 120, base + 60])
    }

    @Test func aDayPageHoldsOnlyTheListedStreams() throws {
        try records.insert(draft(.intake, at: base))
        try records.insert(draft(.insulin, at: base + 1))
        try records.insert([reading("bgl", at: base + 2), reading(at: base + 3)])

        let day = try day(base, streams: [.insulin, .cgm], calendar: Self.utc)

        #expect(day.records.map(\.type) == [.insulin])
        #expect(day.readings.map(\.kind) == ["cgm"])
        #expect(try self.day(base, streams: [], calendar: Self.utc).records.isEmpty)
    }

    /// Clocks go forward in Dublin on 28 March 2027 and back on 31 October: the days are 23 and
    /// 25 hours long, and each record is on the day its local time names.
    @Test func aClockChangeDayIsTwentyThreeOrTwentyFiveHoursLong() throws {
        let calendar = Self.dublin
        let spring = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 28)))
        let autumn = try #require(calendar.date(from: DateComponents(year: 2027, month: 10, day: 31)))
        try records.insert(draft(.intake, at: spring + 23 * 3600 - 1, value: 1))
        try records.insert(draft(.intake, at: spring + 23 * 3600, value: 2))
        try records.insert(draft(.intake, at: autumn + 25 * 3600 - 1, value: 3))
        try records.insert(draft(.intake, at: autumn + 25 * 3600, value: 4))

        let short = try day(spring + 3600, calendar: calendar)
        let long = try day(autumn + 3600, calendar: calendar)

        #expect(short.interval == DateInterval(start: spring, duration: 23 * 3600))
        #expect(short.records.map(\.value) == [1])
        #expect(long.interval == DateInterval(start: autumn, duration: 25 * 3600))
        #expect(long.records.map(\.value) == [3])
        #expect(try day(spring + 23 * 3600, calendar: calendar).records.map(\.value) == [2])
    }

    // MARK: Paging (9.1, 9.8)

    @Test func pagingSkipsDaysWithNothingListed() throws {
        let day = 86_400.0
        try records.insert(draft(.intake, at: base))
        try records.insert(draft(.insulin, at: base - 3 * day))
        try records.insert([reading(at: base - 9 * day), reading("bgl", at: base - 20 * day)])

        func latest(before: Date, _ streams: Set<RecordStream> = Self.all) throws -> Date? {
            try records.read { try log.latestListedTime(before: before, streams: streams, in: $0) }
        }

        #expect(try latest(before: .distantFuture) == base)
        #expect(try latest(before: base) == base - 3 * day, "the time itself is not before it")
        #expect(try latest(before: base - 3 * day) == base - 9 * day)
        #expect(try latest(before: base - 9 * day) == base - 20 * day)
        #expect(try latest(before: base - 20 * day) == nil)
        // A day whose only records are switched off is skipped too.
        #expect(try latest(before: base, [.intake, .bgl]) == base - 20 * day)
        #expect(try latest(before: .distantFuture, []) == nil)
    }

    /// Day pages are read newest first until they hold the rows asked for, down to a stop where
    /// one is given, or until history ends; a day with nothing listed is never read.
    @Test func dayPagesAreReadUntilTheyHoldTheRowsOrReachTheStopOrHistoryEnds() throws {
        let day = 86_400.0
        for offset in [0.0, 2, 3] {
            try records.insert(draft(.intake, at: base - offset * day))
            try records.insert(draft(.meal, at: base - offset * day + 60))
        }
        try records.insert([reading(at: base - day), reading(at: base - day + 60)])

        func pages(before: Date = .distantFuture, stop: Date? = nil, rows: Int?) throws -> (days: [Date], ended: Bool) {
            let read = try records.read { db in
                try log.timelineDays(
                    before: before, stop: stop, rows: rows, streams: [.meal, .intake], calendar: Self.utc, opened: [], in: db
                )
            }
            return (read.days.map(\.interval.start), read.ended)
        }
        let midnight = base - 8 * 3600

        #expect(try pages(rows: 3) == ([midnight, midnight - 2 * day], false), "two rows a day: the second day reaches three")
        #expect(try pages(rows: 2) == ([midnight], false))
        #expect(try pages(rows: 50) == ([midnight, midnight - 2 * day, midnight - 3 * day], true), "the day of readings is skipped")
        #expect(try pages(before: midnight, stop: midnight - 2 * day, rows: nil) == ([midnight - 2 * day], false))
        #expect(try pages(before: midnight, stop: midnight - 3 * day, rows: nil) == ([midnight - 2 * day, midnight - 3 * day], true))
        #expect(try pages(before: midnight - 3 * day, rows: 50) == ([], true))
    }

    // MARK: Runs (9.3)

    @Test func consecutiveCgmReadingsAreOneRun() throws {
        try records.insert((0..<5).map { reading(at: base + Double($0) * 60) })

        let rows = try rows()

        #expect(rows.count == 1)
        let run = try #require(rows.first?.run)
        #expect(run.count == 5)
        #expect(run.first == base)
        #expect(run.last == base + 240)
        #expect(!run.isOpen)
    }

    @Test func aLoneReadingIsNotARun() throws {
        let lone = try records.insert([reading(at: base)])

        #expect(try rows() == [.reading(lone[0], inRun: false)])
    }

    @Test(arguments: ["meal", "intake", "insulin", "activity", "bgl"])
    func aRunBreaksAtAnyOtherListedRecord(_ stream: String) throws {
        try records.insert([reading(at: base), reading(at: base + 60)])
        if stream == "bgl" {
            try records.insert([reading("bgl", at: base + 90)])
        } else {
            try records.insert(draft(EventType(rawValue: stream), at: base + 90))
        }
        try records.insert([reading(at: base + 120), reading(at: base + 180), reading(at: base + 240)])

        let rows = try rows()

        #expect(rows.map(\.shape) == ["run 3", stream, "run 2"])
        // The same data with that record's stream off is one run.
        let without = try self.rows(streams: Self.all.subtracting([RecordStream(rawValue: stream)]))
        #expect(without.map(\.shape) == ["run 5"])
    }

    @Test func aBglReadingIsAlwaysItsOwnRow() throws {
        try records.insert([reading("bgl", at: base), reading("bgl", at: base + 60), reading("bgl", at: base + 120)])

        #expect(try rows().map(\.shape) == ["bgl", "bgl", "bgl"])
    }

    @Test func aRunBreaksAtMidnight() throws {
        let midnight = base + 16 * 3600
        try records.insert([-120, -60, 0, 60, 120].map { reading(at: midnight + $0) })

        let before = try rows(containing: midnight - 1)
        let after = try rows(containing: midnight)

        #expect(before.map(\.shape) == ["run 2"])
        #expect(before.first?.run?.last == midnight - 60)
        #expect(after.map(\.shape) == ["run 3"])
        #expect(after.first?.run?.first == midnight)
    }

    @Test func aRecordBetweenTwoLoneReadingsLeavesNoRun() throws {
        try records.insert([reading(at: base), reading(at: base + 120)])
        try records.insert(draft(.insulin, at: base + 60))

        #expect(try rows().map(\.shape) == ["cgm", "insulin", "cgm"])
    }

    // MARK: Order (9.1)

    @Test func rowsAreNewestFirstAndSameInstantRowsAreInSeqOrder() throws {
        let first = try records.insert(draft(.intake, at: base, value: 1))
        let second = try records.insert(draft(.insulin, at: base, value: 2))
        let third = try records.insert(draft(.intake, at: base, value: 3))
        let later = try records.insert(draft(.activity, at: base + 1))
        let bgl = try records.insert([reading("bgl", at: base), reading("bgl", at: base)])

        let rows = try rows()

        // Events before readings at one instant, each table newest `seq` first.
        #expect(rows == [
            .record(later), .record(third), .record(second), .record(first),
            .reading(bgl[1], inRun: false), .reading(bgl[0], inRun: false),
        ])
        #expect(try self.rows() == rows, "the order is the same at every read")
    }

    @Test func rowIdentitiesAreUniqueAcrossTablesAndRuns() throws {
        // The first event and the first reading both have `seq` 1, as does the run of that reading.
        try records.insert(draft(.intake, at: base + 600))
        let readings = try records.insert([reading(at: base), reading(at: base + 60)])

        let rows = try rows(opened: [readings[0].seq])

        #expect(rows.map(\.id) == [.event(1), .run(1), .reading(2), .reading(1)])
    }

    // MARK: Open runs (9.4)

    @Test func anOpenRunListsItsReadingsUnderIt() throws {
        let readings = try records.insert([reading(at: base), reading(at: base + 60), reading(at: base + 120)])

        let rows = try rows(opened: Set(readings.map(\.seq)))

        #expect(rows.count == 4)
        #expect(rows.first?.run?.isOpen == true)
        #expect(rows.dropFirst() == [
            .reading(readings[2], inRun: true), .reading(readings[1], inRun: true), .reading(readings[0], inRun: true),
        ])
    }

    /// A run's identity is its oldest reading's, so it is the same row as newer readings join it,
    /// and it stays open because readings the user opened are still in it.
    @Test func anOpenRunStaysOpenAsReadingsJoinIt() throws {
        let readings = try records.insert([reading(at: base), reading(at: base + 60)])
        let opened = Set(readings.map(\.seq))
        let before = try #require(try rows(opened: opened).first?.run)

        try records.insert([reading(at: base + 120), reading(at: base + 180)])
        let after = try #require(try rows(opened: opened).first?.run)

        #expect(after.isOpen)
        #expect(after.count == 4)
        #expect(after.id == before.id)
        #expect(try rows(opened: opened).count == 5, "the joined readings are listed with the rest")
    }

    @Test func eachPartOfASplitRunStaysOpen() throws {
        let readings = try records.insert((0..<4).map { reading(at: base + Double($0) * 60) })
        let opened = Set(readings.map(\.seq))

        try records.insert(draft(.intake, at: base + 90))
        let rows = try rows(opened: opened)

        #expect(rows.map(\.shape) == ["run 2", "cgm", "cgm", "intake", "run 2", "cgm", "cgm"])
        #expect(rows.compactMap(\.run).map(\.isOpen) == [true, true])
    }

    @Test func aRunNoReadingOfWhichWasOpenedIsClosed() throws {
        try records.insert([reading(at: base), reading(at: base + 60)])
        try records.insert(draft(.intake, at: base + 90))
        let later = try records.insert([reading(at: base + 120), reading(at: base + 180)])

        let rows = try rows(opened: Set(later.map(\.seq)))

        #expect(rows.map(\.shape) == ["run 2", "cgm", "cgm", "intake", "run 2"])
        #expect(rows.compactMap(\.run).map(\.isOpen) == [true, false])
    }

    // MARK: Query plans (9.8)

    @Test func thePagingSeekAndBothDayReadsUseTheirIndices() throws {
        let plans = try records.read { db in
            try [EventLog.latestEventTimeSQL, EventLog.latestReadingTimeSQL].map {
                try plan($0, arguments: ["x", 0], in: db)
            } + [EventLog.dayEventsSQL, EventLog.dayReadingsSQL].map {
                try plan($0, arguments: ["x", 0, 1], in: db)
            }
        }

        #expect(plans.count == 4)
        for (plan, index) in zip(plans, ["event_stream_time", "reading_kind_time", "event_stream_time", "reading_kind_time"]) {
            #expect(plan.contains(index), "\(plan)")
            #expect(!plan.contains("SCAN"), "\(plan)")
            #expect(!plan.contains("TEMP B-TREE"), "\(plan)")
        }
    }

    // MARK: Helpers

    private func plan(_ sql: String, arguments: StatementArguments, in db: Database) throws -> String {
        try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(sql)", arguments: arguments)
            .map { $0["detail"] as String }
            .joined(separator: "; ")
    }

    private func day(
        _ time: Date, streams: Set<RecordStream> = Self.all, calendar: Calendar = Self.utc
    ) throws -> TimelineDay {
        try records.read { try log.timelineDay(containing: time, streams: streams, calendar: calendar, in: $0) }
    }

    private func rows(
        containing time: Date = base, streams: Set<RecordStream> = Self.all, opened: Set<Int64> = []
    ) throws -> [TimelineRow] {
        Timeline.rows(try day(time, streams: streams), opened: opened)
    }
}

private extension TimelineRow {
    var run: Run? {
        if case .run(let run) = self { run } else { nil }
    }

    /// `run 3` for a run, else the row's stream.
    var shape: String {
        switch self {
        case .record(let event): event.stream.rawValue
        case .reading(let reading, _): reading.kind
        case .run(let run): "run \(run.count)"
        }
    }
}
