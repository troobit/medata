import Foundation
import GRDB
import Platform
import Testing
@testable import Records

/// `EventLog.delete`, `count` and `highWater` against a database in a temporary directory, with a
/// table of notes belonging to events and to readings, as other modules' tables do (records 1.5,
/// 10.7, 10.8, 10.11, 10.12).
final class DeletionTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "DeletionTests-\(UUID())")
    private let storage: Storage
    private let log: EventLog
    private let t0 = Date(timeIntervalSince1970: 1_765_000_000)

    init() throws {
        storage = try Storage(directory: directory, schema: [RecordsSchema.create, Self.dependents])
        log = EventLog(storage: storage, zone: { .gmt })
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Notes that belong to an event or a reading and go with it by cascade. An event whose value
    /// is 99 cannot be deleted, so a test can make a deletion fail part way.
    private static func dependents(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE event_note (event TEXT NOT NULL REFERENCES event(id) ON DELETE CASCADE, note TEXT NOT NULL);
            CREATE TABLE reading_note (reading INTEGER NOT NULL REFERENCES reading(seq) ON DELETE CASCADE, note TEXT NOT NULL);
            CREATE TRIGGER refuse BEFORE DELETE ON event WHEN OLD.value = 99 BEGIN SELECT RAISE(ABORT, 'refused'); END;
            """)
    }

    // MARK: Helpers

    /// GRDB's synchronous `write` and `read`, which an `async` test would otherwise not reach.
    @discardableResult
    private func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    private func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    /// An event at `minutes` after `t0`, with a note.
    @discardableResult
    private func event(_ type: EventType = .intake, at minutes: Double, value: Double = 30) throws -> Event {
        try write { db in
            let event = try log.insert(EventDraft(type: type, time: t0 + minutes * 60, value: value, mark: "manual"), in: db)
            try db.execute(sql: "INSERT INTO event_note (event, note) VALUES (?, ?)", arguments: [event.id.uuidString, "note"])
            return event
        }
    }

    /// A reading at `minutes` after `t0`, with a note.
    @discardableResult
    private func reading(_ kind: String = "cgm", at minutes: Double) throws -> Reading {
        try write { db in
            let draft = ReadingDraft(time: t0 + minutes * 60, value: 6.2, kind: kind, mark: kind == "bgl" ? "manual" : "libre")
            let reading = try #require(try log.insert([draft], in: db).first)
            try db.execute(sql: "INSERT INTO reading_note (reading, note) VALUES (?, ?)", arguments: [reading.seq, "note"])
            return reading
        }
    }

    /// The seqs left in each table, and the owners of the notes left.
    private func remaining() throws -> (events: [Int64], readings: [Int64], eventNotes: [String], readingNotes: [Int64]) {
        try read { db in
            (
                try Int64.fetchAll(db, sql: "SELECT seq FROM event ORDER BY seq"),
                try Int64.fetchAll(db, sql: "SELECT seq FROM reading ORDER BY seq"),
                try String.fetchAll(db, sql: "SELECT event FROM event_note ORDER BY event"),
                try Int64.fetchAll(db, sql: "SELECT reading FROM reading_note ORDER BY reading")
            )
        }
    }

    /// Counts the scope, deletes it, and gives both results.
    private func countAndDelete(_ scope: DeletionScope) throws -> (counted: Int, deleted: Int) {
        let counted = try read { try log.count(scope, in: $0) }
        let deleted = try write { try log.delete(scope, in: $0) }
        return (counted, deleted)
    }

    // MARK: Scopes (10.3–10.5, 10.7, 10.8)

    @Test func rowsDeletesExactlyTheNamedRowsWithTheirDependents() throws {
        let kept = try event(at: 0)
        let gone = try event(.insulin, at: 1)
        let keptReading = try reading(at: 2)
        let goneReading = try reading("bgl", at: 3)

        let result = try countAndDelete(.rows(events: [gone.seq], readings: [goneReading.seq]))
        #expect(result == (2, 2))
        let left = try remaining()
        #expect(left.events == [kept.seq] && left.readings == [keptReading.seq])
        #expect(left.eventNotes == [kept.id.uuidString] && left.readingNotes == [keptReading.seq])
    }

    /// `[from, to)`: a record at `from` and one a millisecond before `to` are in it; one at `to`
    /// and one a millisecond before `from` are not.
    @Test func datesDeletesExactlyTheRowsInItsRangeInBothTables() throws {
        let from = t0 + 60 * 60
        let to = t0 + 120 * 60
        let millisecond = 0.001 / 60
        let before = try event(at: 60 - millisecond)
        let atFrom = try event(.meal, at: 60)
        let lastIn = try event(.activity, at: 120 - millisecond)
        let atTo = try event(at: 120)
        let readingBefore = try reading(at: 60 - millisecond)
        let cgmIn = try reading(at: 60)
        let bglIn = try reading("bgl", at: 90)
        let readingAtTo = try reading("bgl", at: 120)

        let upTo = try read { try log.highWater(in: $0) }
        let result = try countAndDelete(.dates(from: from, to: to, upTo: upTo))
        #expect(result == (4, 4))
        let left = try remaining()
        #expect(left.events == [before.seq, atTo.seq])
        #expect(left.readings == [readingBefore.seq, readingAtTo.seq])
        #expect(Set(left.eventNotes) == [before.id.uuidString, atTo.id.uuidString])
        #expect(left.readingNotes == [readingBefore.seq, readingAtTo.seq])
        #expect(![atFrom.seq, lastIn.seq].contains { left.events.contains($0) } && !left.readings.contains(cgmIn.seq))
        #expect(!left.readings.contains(bglIn.seq))
    }

    @Test func allDeletesEveryRowInBothTables() throws {
        try event(at: 0)
        try event(.meal, at: -10_000)
        try reading(at: 5)
        try reading("bgl", at: 50_000)

        let upTo = try read { try log.highWater(in: $0) }
        #expect(upTo.event >= 2 && upTo.reading >= 2)
        let result = try countAndDelete(.all(upTo: upTo))
        #expect(result == (4, 4))
        let left = try remaining()
        #expect(left.events.isEmpty && left.readings.isEmpty && left.eventNotes.isEmpty && left.readingNotes.isEmpty)
    }

    @Test func anEmptyDatabaseHasAHighWaterOfZero() throws {
        let upTo = try read { try log.highWater(in: $0) }
        #expect(upTo == HighWater(event: 0, reading: 0))
        #expect(try countAndDelete(.all(upTo: upTo)) == (0, 0))
    }

    /// 10.7: a record that arrives after the count is above `upTo` and stays, with its dependents.
    @Test(arguments: ["dates", "all"]) func aRowInsertedAfterTheHighWaterSurvives(scope name: String) throws {
        try event(at: 10)
        try reading(at: 10)
        let upTo = try read { try log.highWater(in: $0) }
        let scope: DeletionScope = name == "all" ? .all(upTo: upTo) : .dates(from: t0, to: t0 + 3600, upTo: upTo)
        let counted = try read { try log.count(scope, in: $0) }

        let lateEvent = try event(.insulin, at: 20)
        let lateReading = try reading("bgl", at: 20)
        let deleted = try write { try log.delete(scope, in: $0) }

        #expect(counted == 2 && deleted == 2)
        let left = try remaining()
        #expect(left.events == [lateEvent.seq] && left.readings == [lateReading.seq])
        #expect(left.eventNotes == [lateEvent.id.uuidString] && left.readingNotes == [lateReading.seq])
    }

    @Test func aRowAlreadyGoneIsSkipped() throws {
        let first = try event(at: 0)
        let second = try event(at: 1)
        let firstReading = try reading(at: 0)
        let secondReading = try reading(at: 1)
        try write { try log.delete(.rows(events: [first.seq], readings: [firstReading.seq]), in: $0) }

        let both = DeletionScope.rows(events: [first.seq, second.seq], readings: [firstReading.seq, secondReading.seq])
        #expect(try countAndDelete(both) == (2, 2))
        let left = try remaining()
        #expect(left.events.isEmpty && left.readings.isEmpty)
    }

    /// 1.5, 10.11: a statement that fails rolls back the whole deletion, readings included.
    @Test func aFailingStatementLeavesEveryTableUnchanged() async throws {
        try event(at: 0)
        try event(.meal, at: 1, value: 99)
        try reading(at: 0)
        try reading("bgl", at: 1)
        let before = try remaining()
        var changes = log.changes().makeAsyncIterator()

        let upTo = try read { try log.highWater(in: $0) }
        #expect(throws: DatabaseError.self) {
            try self.write { try self.log.delete(.all(upTo: upTo), in: $0) }
        }
        let after = try remaining()
        #expect(after == before)

        let marker = try event(.activity, at: 30)
        let next = await changes.next()
        #expect(next == EventChange(streams: [.activity], span: marker.time ... marker.time), "the failed deletion announced nothing")
    }

    // MARK: Changes (1.4, 1.5)

    /// One deletion is one transaction and so one `EventChange`, covering the streams and times it
    /// removed.
    @Test func aDeletionYieldsOneChange() async throws {
        let intake = try event(at: 0)
        let insulin = try event(.insulin, at: 30)
        let cgm = try reading(at: 10)
        let bgl = try reading("bgl", at: 90)
        try event(.meal, at: 500)
        var changes = log.changes().makeAsyncIterator()

        try write { try log.delete(.rows(events: [intake.seq, insulin.seq], readings: [cgm.seq, bgl.seq]), in: $0) }
        let rows = await changes.next()
        #expect(rows == EventChange(streams: [.intake, .insulin, .cgm, .bgl], span: intake.time ... bgl.time))

        let late = try event(.activity, at: 600)
        _ = await changes.next()
        let upTo = try read { try log.highWater(in: $0) }
        try write { try log.delete(.dates(from: t0 + 400 * 60, to: t0 + 700 * 60, upTo: upTo), in: $0) }
        let dates = await changes.next()
        #expect(dates?.streams == [.meal, .activity])
        #expect(dates?.span.map { $0.lowerBound <= t0 + 500 * 60 && $0.upperBound >= late.time } == true)

        let last = try reading(at: 1_000)
        _ = await changes.next()
        let all = try read { try log.highWater(in: $0) }
        try write { try log.delete(.all(upTo: all), in: $0) }
        let everything = await changes.next()
        #expect(everything == EventChange(streams: [.cgm], span: last.time ... last.time), "only the reading was left")
    }

    @Test func aScopeHoldingNoRowDeletesNothingAndAnnouncesNothing() async throws {
        let kept = try event(at: 0)
        var changes = log.changes().makeAsyncIterator()
        let upTo = try read { try log.highWater(in: $0) }

        #expect(try countAndDelete(.rows(events: [], readings: [])) == (0, 0))
        #expect(try countAndDelete(.rows(events: [kept.seq + 1], readings: [1])) == (0, 0))
        #expect(try countAndDelete(.dates(from: t0 + 60, to: t0 + 120, upTo: upTo)) == (0, 0))
        #expect(try remaining().events == [kept.seq])

        let marker = try event(.activity, at: 30)
        let next = await changes.next()
        #expect(next == EventChange(streams: [.activity], span: marker.time ... marker.time))
    }

    /// `Select All` can mark more rows than one statement takes arguments.
    @Test func rowsTakesMoreSeqsThanAStatementTakesArguments() throws {
        let readings = try write { db in
            try log.insert((0 ..< 40_000).map { ReadingDraft(time: t0 + Double($0) * 60, value: 6, kind: "cgm", mark: "libre") }, in: db)
        }
        let scope = DeletionScope.rows(events: [], readings: Set(readings.map(\.seq)))
        #expect(try countAndDelete(scope) == (40_000, 40_000))
        #expect(try remaining().readings.isEmpty)
    }

    // MARK: Meals in a scope (10.8)

    @Test func theMealsInAScopeAreListed() throws {
        let meal = try event(.meal, at: 0)
        let other = try event(.meal, at: 100)
        try event(.intake, at: 0)
        let upTo = try read { try log.highWater(in: $0) }

        let rows = try read { try log.ids(of: .meal, in: .rows(events: [meal.seq], readings: []), in: $0) }
        let dates = try read { try log.ids(of: .meal, in: .dates(from: t0, to: t0 + 3600, upTo: upTo), in: $0) }
        let all = try read { try log.ids(of: .meal, in: .all(upTo: upTo), in: $0) }
        #expect(rows == [meal.id] && dates == [meal.id] && Set(all) == [meal.id, other.id])
    }

    // MARK: Select All and Delete by Date (10.2, 10.4)

    @Test func theSeqsOfAStreamAreEveryStoredRowOfIt() throws {
        let intakes = [try event(at: 0), try event(at: 5)]
        try event(.meal, at: 1)
        let cgm = try reading(at: 2)
        try reading("bgl", at: 3)

        #expect(try read { try log.seqs(in: .intake, in: $0) }.sorted() == intakes.map(\.seq))
        #expect(try read { try log.seqs(in: .cgm, in: $0) } == [cgm.seq])
        #expect(try read { try log.seqs(in: .activity, in: $0) }.isEmpty)
    }

    /// Whole local days, the first from its midnight and the last to the next midnight, including
    /// the 25-hour day the clocks go back in Dublin.
    @Test func daysRunFromTheFirstMidnightToTheMidnightAfterTheLast() throws {
        let dublin = try #require(TimeZone(identifier: "Europe/Dublin"))
        let calendar = Calendar.medata(zone: dublin)
        let upTo = HighWater(event: 3, reading: 4)
        let saturday = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 15)))
        let sunday = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 9)))
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 24)))
        let end = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 26)))

        #expect(DeletionScope.days(from: saturday, through: sunday, calendar: calendar, upTo: upTo) == .dates(from: start, to: end, upTo: upTo))
        #expect(end.timeIntervalSince(start) == 49 * 3600)
        let oneDay = DeletionScope.days(from: sunday, through: sunday, calendar: calendar, upTo: upTo)
        #expect(oneDay == .dates(from: start + 24 * 3600, to: end, upTo: upTo))
    }

    // MARK: Query plans (10.12)

    /// Both counts of `Delete by Date…` are answered from a covering index.
    @Test func theDateCountsUseCoveringIndices() throws {
        let scope = DeletionScope.dates(from: t0, to: t0 + 3600, upTo: HighWater(event: 10, reading: 10))
        let statements = EventLog.countStatements(scope)
        #expect(statements.count == 2)
        for (statement, index) in zip(statements, ["event_time", "reading_kind_time"]) {
            let plan = try read { try Row.fetchAll($0, sql: "EXPLAIN QUERY PLAN \(statement.sql)", arguments: statement.arguments) }
                .map { $0["detail"] as String }
            #expect(plan.contains { $0.contains("COVERING INDEX \(index)") }, "\(plan)")
            #expect(!plan.contains { $0.hasPrefix("SCAN") }, "\(plan)")
        }
    }
}
