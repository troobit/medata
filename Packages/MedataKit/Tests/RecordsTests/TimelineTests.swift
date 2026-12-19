import Foundation
import GRDB
import Platform
import Testing
@testable import Records

/// Day pages, paging and `Timeline.rows` against a database in a temporary directory, in
/// `Europe/Dublin` (records 1.6, 9.1, 9.3, 9.4, 9.8).
final class TimelineTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "TimelineTests-\(UUID())")
    private let storage: Storage
    private let log: EventLog
    private let calendar: Calendar
    private let everything: Set<RecordStream> = [.meal, .intake, .insulin, .bgl, .cgm, .activity]

    init() throws {
        storage = try Storage(directory: directory, schema: [RecordsSchema.create])
        let dublin = try #require(TimeZone(identifier: "Europe/Dublin"))
        log = EventLog(storage: storage, zone: { dublin })
        calendar = .medata(zone: dublin)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Helpers

    /// GRDB's synchronous `write` and `read`.
    @discardableResult
    private func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    private func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    /// Local time in Dublin on `day` 2026-01-`day`, or another month where given.
    private func at(_ hour: Int, _ minute: Int, second: Int = 0, day: Int = 15, month: Int = 1) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second)))
    }

    @discardableResult
    private func event(_ type: EventType, at time: Date) throws -> Event {
        try write { try log.insert(EventDraft(type: type, time: time, value: 30, mark: "manual"), in: $0) }
    }

    @discardableResult
    private func readings(_ kind: String, at times: [Date]) throws -> [Reading] {
        let drafts = times.map { ReadingDraft(time: $0, value: 6.2, kind: kind, mark: kind == "bgl" ? "manual" : "libre") }
        return try write { try log.insert(drafts, in: $0) }
    }

    /// One `cgm` reading a minute from `hour:minute`, `count` of them.
    @discardableResult
    private func cgm(from hour: Int, _ minute: Int, count: Int, day: Int = 15) throws -> [Reading] {
        let start = try at(hour, minute, day: day)
        return try readings("cgm", at: (0 ..< count).map { start + Double($0) * 60 })
    }

    private func day(_ time: Date, streams: Set<RecordStream>? = nil) throws -> TimelineDay {
        try read { try log.timelineDay(containing: time, streams: streams ?? everything, calendar: calendar, in: $0) }
    }

    private func rows(_ time: Date, streams: Set<RecordStream>? = nil, opened: Set<Int64> = []) throws -> [TimelineRow] {
        Timeline.rows(try day(time, streams: streams), opened: opened)
    }

    /// The runs among `rows`, newest first.
    private func runs(_ rows: [TimelineRow]) -> [Run] {
        rows.compactMap { if case .run(let run) = $0 { run } else { nil } }
    }

    /// Each row as a short word, newest first: `run<count>`, `cgm`, `bgl`, an event's type, and
    /// `+cgm` for a reading listed under an open run.
    private func shape(_ rows: [TimelineRow]) -> [String] {
        rows.map { row in
            switch row {
            case .record(let event): event.type.rawValue
            case .reading(let reading, let inRun): (inRun ? "+" : "") + reading.kind
            case .run(let run): "run\(run.count)"
            }
        }
    }

    // MARK: Calendar (1.6)

    @Test func theMedataCalendarIsGregorianEnIEFromMondayInTheGivenZone() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let calendar = Calendar.medata(zone: zone)
        #expect(calendar.identifier == .gregorian)
        #expect(calendar.locale?.identifier == "en_IE")
        #expect(calendar.firstWeekday == 2)
        #expect(calendar.timeZone == zone)
    }

    // MARK: Runs (9.3)

    @Test func runsAreCgmOnlyAndBreakAtAnyOtherListedRecordAndAtABglReading() throws {
        try cgm(from: 10, 0, count: 3)                              // 10:00–10:02
        try event(.intake, at: try at(10, 2, second: 30))
        try cgm(from: 10, 3, count: 2)                              // 10:03–10:04
        try readings("bgl", at: [try at(10, 4, second: 30)])
        try cgm(from: 10, 5, count: 1)                              // 10:05

        let rows = try rows(try at(12, 0))
        #expect(shape(rows) == ["cgm", "bgl", "run2", "intake", "run3"])
        let runs = runs(rows)
        #expect(try runs.map(\.first) == [at(10, 3), at(10, 0)])
        #expect(try runs.map(\.last) == [at(10, 4), at(10, 2)])
        #expect(runs.allSatisfy { !$0.isOpen })
    }

    /// A record whose stream is off is not listed, so it no longer breaks the run.
    @Test(arguments: [RecordStream.intake, .bgl, .insulin])
    func theSameDataWithTheBreakingStreamOffGivesOneRun(breaker: RecordStream) throws {
        try cgm(from: 10, 0, count: 2)
        if breaker == .bgl {
            try readings("bgl", at: [try at(10, 1, second: 30)])
        } else {
            try event(EventType(rawValue: breaker.rawValue), at: try at(10, 1, second: 30))
        }
        try cgm(from: 10, 2, count: 2)

        #expect(shape(try rows(try at(12, 0))) == ["run2", breaker.rawValue, "run2"])
        let off = try rows(try at(12, 0), streams: everything.subtracting([breaker]))
        #expect(shape(off) == ["run4"])
        #expect(runs(off).first?.seqs.count == 4)
    }

    @Test func aLoneReadingIsNotARun() throws {
        try cgm(from: 10, 0, count: 1)
        try event(.meal, at: try at(10, 0, second: 30))
        try cgm(from: 10, 1, count: 2)
        #expect(shape(try rows(try at(12, 0))) == ["run2", "meal", "cgm"])

        try cgm(from: 9, 0, count: 1, day: 16)
        #expect(shape(try rows(try at(12, 0, day: 16))) == ["cgm"])
    }

    @Test func aDayPageEndsAtMidnightSoNoRunCrossesIt() throws {
        let before = try at(23, 58, day: 15)
        try readings("cgm", at: [before, before + 60, before + 120, before + 180])   // 23:58, 23:59, 00:00, 00:01

        let first = try day(before)
        #expect(try first.interval == DateInterval(start: at(0, 0, day: 15), end: at(0, 0, day: 16)))
        #expect(shape(Timeline.rows(first, opened: [])) == ["run2"])
        #expect(try runs(Timeline.rows(first, opened: [])).first?.last == at(23, 59, day: 15))
        let second = try rows(try at(0, 0, day: 16))
        #expect(shape(second) == ["run2"])
        #expect(try runs(second).first?.first == at(0, 0, day: 16))
    }

    @Test func aRunCountsItsReadingsAndIsKnownByItsOldestReading() throws {
        let stored = try cgm(from: 10, 0, count: 5)
        let run = try #require(runs(try rows(try at(12, 0))).first)
        #expect(run.count == 5)
        #expect(run.seqs == stored.map(\.seq))
        #expect(TimelineRow.run(run).id == .run(stored[0].seq))

        try cgm(from: 10, 5, count: 1)
        let joined = try #require(runs(try rows(try at(12, 0))).first)
        #expect(joined.count == 6 && TimelineRow.run(joined).id == .run(stored[0].seq), "a newer reading joining keeps the id")
    }

    // MARK: Order (9.1)

    /// Newest first; at one instant every event lists above every reading, each table in
    /// descending `seq`, whatever order the rows were written in.
    @Test func recordsAtOneInstantAreAlwaysInTheSameOrder() throws {
        let t = try at(10, 0)
        let bgl = try readings("bgl", at: [t])[0]
        let insulin = try event(.insulin, at: t)
        let cgm = try readings("cgm", at: [t])[0]
        let intake = try event(.intake, at: t)
        let meal = try event(.meal, at: t)
        let later = try event(.activity, at: t + 0.001)

        let expected: [TimelineRow.ID] = [
            .event(later.seq), .event(meal.seq), .event(intake.seq), .event(insulin.seq), .reading(cgm.seq), .reading(bgl.seq),
        ]
        #expect(try rows(t).map(\.id) == expected)
        #expect(try rows(t).map(\.id) == expected, "a second read gives the same order")
    }

    @Test func aDayPageHoldsOnlyItsListedStreamsOldestFirst() throws {
        let meal = try event(.meal, at: try at(9, 0))
        try event(.insulin, at: try at(8, 0))
        let intake = try event(.intake, at: try at(7, 0))
        let bgl = try readings("bgl", at: [try at(10, 0)])
        try cgm(from: 11, 0, count: 2)

        let page = try day(try at(12, 0), streams: [.meal, .intake, .bgl])
        #expect(page.records == [intake, meal])
        #expect(page.readings == bgl)
    }

    // MARK: Open runs (9.4)

    @Test func openStateFollowsReadingsThroughAJoinAndASplit() throws {
        let first = try cgm(from: 10, 0, count: 4)                  // 10:00–10:03
        var opened = Set(try #require(runs(try rows(try at(12, 0))).first).seqs)
        #expect(Set(first.map(\.seq)) == opened)
        #expect(shape(try rows(try at(12, 0), opened: opened)) == ["run4", "+cgm", "+cgm", "+cgm", "+cgm"])

        // A reading joins: the run stays open and lists it.
        let joined = try cgm(from: 10, 4, count: 1)[0]
        let afterJoin = try rows(try at(12, 0), opened: opened)
        #expect(shape(afterJoin) == ["run5", "+cgm", "+cgm", "+cgm", "+cgm", "+cgm"])
        #expect(afterJoin.contains { $0.id == .reading(joined.seq) })

        // A record splits it: both parts stay open.
        try event(.intake, at: try at(10, 1, second: 30))
        let split = try rows(try at(12, 0), opened: opened)
        #expect(shape(split) == ["run3", "+cgm", "+cgm", "+cgm", "intake", "run2", "+cgm", "+cgm"])

        // Closing one part removes its readings from the set; the other stays open.
        let newer = try #require(runs(split).first)
        opened.subtract(newer.seqs)
        #expect(shape(try rows(try at(12, 0), opened: opened)) == ["run3", "intake", "run2", "+cgm", "+cgm"])
    }

    // MARK: Paging (9.1, 9.8)

    @Test func pagingSkipsDaysWithNothingListed() throws {
        let oldest = try event(.intake, at: try at(9, 0, day: 12))
        try cgm(from: 9, 0, count: 3, day: 13)                      // only readings
        let newest = try event(.meal, at: try at(9, 0, day: 14))
        let withoutCgm = everything.subtracting([.cgm])

        func latest(before: Date, _ streams: Set<RecordStream>) throws -> Date? {
            try read { try log.latestListedTime(before: before, streams: streams, in: $0) }
        }
        #expect(try latest(before: .distantFuture, withoutCgm) == newest.time)
        #expect(try latest(before: at(0, 0, day: 14), withoutCgm) == oldest.time, "the day of readings is skipped")
        #expect(try latest(before: at(0, 0, day: 14), everything) == at(9, 2, day: 13), "with cgm on it is not")
        #expect(try latest(before: at(0, 0, day: 12), everything) == nil, "history ends")
        #expect(try latest(before: .distantFuture, []) == nil)
    }

    /// Day pages are read newest first until they hold the rows asked for, down to a stop day where
    /// one is given, or until history ends; a day with nothing listed is never read.
    @Test func dayPagesAreReadUntilTheyHoldTheRowsOrReachTheStopOrHistoryEnds() throws {
        for day in [10, 12, 13] {
            try event(.intake, at: try at(9, 0, day: day))
            try event(.meal, at: try at(12, 0, day: day))
        }
        try cgm(from: 9, 0, count: 3, day: 11)                      // only readings

        func pages(before: Date = .distantFuture, stop: Date? = nil, rows: Int?) throws -> (days: [Int], ended: Bool) {
            let read = try read { db in
                try log.timelineDays(
                    before: before, stop: stop, rows: rows, streams: [.meal, .intake], calendar: calendar, opened: [], in: db
                )
            }
            return (read.days.map { calendar.component(.day, from: $0.interval.start) }, read.ended)
        }
        #expect(try pages(rows: 3) == ([13, 12], false), "two rows a day: the second day reaches three")
        #expect(try pages(rows: 2) == ([13], false))
        #expect(try pages(rows: 50) == ([13, 12, 10], true), "the day of readings is skipped and history ends")
        #expect(try pages(before: at(0, 0, day: 13), stop: at(0, 0, day: 11), rows: nil) == ([12], false))
        #expect(try pages(before: at(0, 0, day: 13), stop: at(0, 0, day: 10), rows: nil) == ([12, 10], true))
        #expect(try pages(before: at(0, 0, day: 10), rows: 50) == ([], true))
    }

    // MARK: Clock changes (1.6)

    /// Dublin's clocks go forward at 01:00 on 29 March 2026 and back at 02:00 on 25 October 2026.
    @Test func aClockChangeDayIs23Or25HoursAndHoldsEveryReadingOfIt() throws {
        for (month, day, hours) in [(3, 29, 23.0), (10, 25, 25.0)] {
            let start = try at(0, 0, day: day, month: month)
            let end = try at(0, 0, day: day + 1, month: month)
            let inside = [start, start + 3 * 3600, end - 60]
            try readings("bgl", at: [start - 60] + inside + [end])

            let page = try self.day(try at(12, 0, day: day, month: month))
            #expect(page.interval.duration == hours * 3600)
            #expect(page.readings.map(\.time) == inside)
        }
    }

    // MARK: Query plans (9.8)

    /// The paging seek and both day reads are answered from their indices: no table scan and no
    /// temporary b-tree.
    @Test func thePagingSeekAndTheDayReadsUseTheIndices() throws {
        let cases: [(sql: String, arguments: StatementArguments, index: String)] = [
            (EventLog.latestEventTimeSQL, ["meal", 0], "event_stream_time"),
            (EventLog.latestReadingTimeSQL, ["cgm", 0], "reading_kind_time"),
            (EventLog.dayEventsSQL, ["meal", 0, 1], "event_stream_time"),
            (EventLog.dayReadingsSQL, ["cgm", 0, 1], "reading_kind_time"),
        ]
        for (sql, arguments, index) in cases {
            let plan = try read { try Row.fetchAll($0, sql: "EXPLAIN QUERY PLAN \(sql)", arguments: arguments) }
                .map { $0["detail"] as String }
            #expect(plan.contains { $0.contains(index) }, "\(plan)")
            #expect(!plan.contains { $0.hasPrefix("SCAN") }, "\(plan)")
            #expect(!plan.contains { $0.contains("TEMP B-TREE") }, "\(plan)")
        }
    }
}
