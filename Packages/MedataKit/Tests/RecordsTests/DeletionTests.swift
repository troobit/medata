import Foundation
import GRDB
import Testing
@testable import Records

/// `EventLog.delete`, `count` and `highWater` (records 1.5, 10.7, 10.8, 10.11, 10.12).
///
/// `note` stands for a table another module keeps about an event and `reading_note` for one about
/// a reading; each names its owner with a cascading foreign key, as the design's Data flow says.
struct DeletionTests {
    private let records: RecordsDatabase
    private var log: EventLog { records.log }

    init() throws {
        records = try RecordsDatabase(extra: [Self.dependents])
    }

    private static func dependents(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE note (event TEXT NOT NULL REFERENCES event(id) ON DELETE CASCADE, text TEXT NOT NULL);
            CREATE TABLE reading_note (reading_seq INTEGER NOT NULL REFERENCES reading(seq) ON DELETE CASCADE, text TEXT NOT NULL);
            """)
    }

    // MARK: Scopes (10.7)

    @Test func rowsDeletesExactlyTheNamedRowsOfBothTables() throws {
        let events = try (0..<4).map { try records.insert(draft(.intake, at: base + Double($0), value: Double($0))) }
        let readings = try records.insert((0..<4).map { reading(at: base + Double($0), value: Double($0)) })

        let deleted = try records.write { db in
            try log.delete(.rows(events: [events[1].seq, events[3].seq], readings: [readings[0].seq]), in: db)
        }

        #expect(deleted == 3)
        #expect(try eventSeqs() == [events[0].seq, events[2].seq])
        #expect(try readingSeqs() == [readings[1].seq, readings[2].seq, readings[3].seq])
    }

    /// More rows than one statement can name.
    @Test func rowsDeletesAsManyRowsAsAreNamed() throws {
        let readings = try records.insert((0..<2500).map { reading(at: base + Double($0)) })
        let kept = readings[1200].seq
        let scope = DeletionScope.rows(events: [], readings: Set(readings.map(\.seq)).subtracting([kept]))

        #expect(try records.read { try log.count(scope, in: $0) } == 2499)
        #expect(try records.write { try log.delete(scope, in: $0) } == 2499)
        #expect(try readingSeqs() == [kept])
    }

    @Test func aRowAlreadyGoneIsSkipped() throws {
        let event = try records.insert(draft(.intake))
        let gone = try records.insert(draft(.insulin))
        let reading = try #require(try records.insert([reading()]).first)
        let scope = DeletionScope.rows(events: [event.seq, gone.seq, 999], readings: [reading.seq, 999])
        try records.write { try log.delete(.rows(events: [gone.seq], readings: []), in: $0) }

        #expect(try records.read { try log.count(scope, in: $0) } == 2)
        #expect(try records.write { try log.delete(scope, in: $0) } == 2)
        #expect(try eventSeqs().isEmpty)
        #expect(try readingSeqs().isEmpty)
    }

    @Test func datesDeletesTheInstantsFromTheFirstUpToButNotTheSecondInBothTables() throws {
        let from = base, to = base + 86_400
        let times = [ms(-1), from, ms(86_399_999), to]
        let events = try times.map { try records.insert(draft(.activity, at: $0)) }
        let readings = try records.insert(times.map { reading("bgl", at: $0) } + times.map { reading("ketone", at: $0) })
        let scope = DeletionScope.dates(from: from, to: to, upTo: try highWater())

        #expect(try records.read { try log.count(scope, in: $0) } == 6)
        #expect(try records.write { try log.delete(scope, in: $0) } == 6)
        #expect(try eventSeqs() == [events[0].seq, events[3].seq])
        #expect(try readingSeqs() == [readings[0], readings[3], readings[4], readings[7]].map(\.seq))
    }

    @Test func allDeletesEveryRowOfBothTables() throws {
        try records.insert(draft(.meal))
        try records.insert(draft(EventType(rawValue: "sleep")))
        try records.insert([reading(), reading("bgl"), reading("ketone")])
        let scope = DeletionScope.all(upTo: try highWater())

        #expect(try records.read { try log.count(scope, in: $0) } == 5)
        #expect(try records.write { try log.delete(scope, in: $0) } == 5)
        #expect(try eventSeqs().isEmpty)
        #expect(try readingSeqs().isEmpty)
    }

    /// A record that arrives after the count is above the high water and is not deleted (10.7).
    @Test(arguments: [true, false])
    func aRowInsertedAfterTheHighWaterSurvivesWithItsDependents(all: Bool) throws {
        let counted = try records.insert(draft(.intake, mark: "manual"))
        let countedReading = try #require(try records.insert([reading()]).first)
        try note(counted, "counted")
        try note(countedReading, "counted")
        let upTo = try highWater()
        let scope: DeletionScope = all ? .all(upTo: upTo) : .dates(from: base - 60, to: base + 60, upTo: upTo)
        #expect(try records.read { try log.count(scope, in: $0) } == 2)

        let late = try records.insert(draft(.intake, mark: "manual"))
        let lateReading = try #require(try records.insert([reading()]).first)
        try note(late, "late")
        try note(lateReading, "late")

        #expect(try records.read { try log.count(scope, in: $0) } == 2)
        #expect(try records.write { try log.delete(scope, in: $0) } == 2)
        #expect(try eventSeqs() == [late.seq])
        #expect(try readingSeqs() == [lateReading.seq])
        #expect(try notes() == ["late", "late"])
        #expect(try highWater() == HighWater(event: late.seq, reading: lateReading.seq))
    }

    @Test func theHighWaterOfAnEmptyLogIsZeroAndAfterADeletionNoSeqIsReused() throws {
        #expect(try highWater() == HighWater(event: 0, reading: 0))
        let event = try records.insert(draft(.intake))
        let reading = try #require(try records.insert([reading()]).first)
        let upTo = try highWater()
        #expect(upTo == HighWater(event: event.seq, reading: reading.seq))

        try records.write { try log.delete(.all(upTo: upTo), in: $0) }

        #expect(try highWater() == upTo, "the greatest seq issued, not the greatest stored")
        #expect(try records.insert(draft(.intake)).seq > event.seq)
    }

    // MARK: Dependents and failure (1.5, 10.8, 10.11)

    @Test func whatBelongsToADeletedRecordGoesWithIt() throws {
        let deleted = try records.insert(draft(.meal))
        let kept = try records.insert(draft(.meal))
        let readings = try records.insert([reading(), reading(at: base + 60)])
        try note(deleted, "deleted")
        try note(kept, "kept")
        try note(readings[0], "deleted")
        try note(readings[1], "kept")

        try records.write { try log.delete(.rows(events: [deleted.seq], readings: [readings[0].seq]), in: $0) }

        #expect(try notes() == ["kept", "kept"])
    }

    /// A reading that something refuses to let go fails the second statement, after the events
    /// were deleted by the first.
    @Test func aFailingStatementLeavesEveryTableUnchanged() throws {
        let event = try records.insert(draft(.intake))
        let reading = try #require(try records.insert([reading()]).first)
        try note(event, "event")
        try records.write { db in
            try db.execute(sql: "CREATE TEMP TRIGGER refuse BEFORE DELETE ON reading BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }
        let scope = DeletionScope.all(upTo: try highWater())

        #expect(throws: DatabaseError.self) {
            try records.write { try log.delete(scope, in: $0) }
        }

        #expect(try eventSeqs() == [event.seq])
        #expect(try readingSeqs() == [reading.seq])
        #expect(try notes() == ["event"])
    }

    // MARK: Changes (1.4)

    @Test func aDeletionYieldsOneChangeCoveringWhatItDeleted() async throws {
        try records.insert(draft(.intake, at: base - 600))
        try records.insert(draft(.insulin, at: base))
        try records.insert(draft(.activity, at: base + 86_400))
        try records.insert([reading(at: base + 300), reading("bgl", at: base + 900)])
        let upTo = try highWater()
        var changes = log.changes().makeAsyncIterator()

        try records.write { try log.delete(.dates(from: base - 600, to: base + 900, upTo: upTo), in: $0) }
        let change = try #require(await changes.next())
        #expect(change.streams == [.intake, .insulin, .cgm])
        #expect(change.span == (base - 600)...(base + 300))

        try records.write { try log.delete(.all(upTo: upTo), in: $0) }
        let rest = try #require(await changes.next())
        #expect(rest.streams == [.activity, .bgl])
        #expect(rest.span == (base + 900)...(base + 86_400))
    }

    @Test func aDeletionOfNothingYieldsNoChange() async throws {
        var changes = log.changes().makeAsyncIterator()

        let deleted = try records.write { try log.delete(.all(upTo: try log.highWater(in: $0)), in: $0) }
        #expect(deleted == 0)

        try records.insert(draft(.activity))
        #expect(await changes.next()?.streams == [.activity])
    }

    // MARK: What a scope holds

    @Test func theIdentitiesOfATypeInAScopeAreItsEventsOfThatType() throws {
        let meal = try records.insert(draft(.meal))
        let other = try records.insert(draft(.meal, at: base + 86_400))
        let intake = try records.insert(draft(.intake))
        let upTo = try highWater()
        let late = try records.insert(draft(.meal))

        let ids: (DeletionScope) throws -> Set<UUID> = { scope in
            Set(try records.read { try log.ids(of: .meal, in: scope, in: $0) })
        }
        #expect(try ids(.all(upTo: upTo)) == [meal.id, other.id])
        #expect(try ids(.dates(from: base, to: base + 60, upTo: upTo)) == [meal.id])
        #expect(try ids(.rows(events: [other.seq, intake.seq, late.seq], readings: [])) == [other.id, late.id])
    }

    @Test func theSeqsOfAStreamAreItsRowsInItsOwnTable() throws {
        let intake = try records.insert(draft(.intake))
        try records.insert(draft(.insulin))
        let readings = try records.insert([reading(), reading("bgl"), reading(at: base + 60)])

        #expect(try records.read { try log.seqs(in: .intake, in: $0) } == [intake.seq])
        #expect(try records.read { try log.seqs(in: .cgm, in: $0) } == [readings[0].seq, readings[2].seq])
        #expect(try records.read { try log.seqs(in: .meal, in: $0) }.isEmpty)
    }

    // MARK: Size (10.12)

    /// The count that follows a date change reads index entries only.
    @Test func thePlansForBothDateCountsNameCoveringIndices() throws {
        try records.insert([reading(), reading("bgl")])
        let plans = try records.read { db in
            try log.filters(.dates(from: base, to: base + 1, upTo: HighWater(event: 1, reading: 1)), in: db).map { filter in
                try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(EventLog.countSQL(filter))", arguments: filter.arguments)
                    .map { $0["detail"] as String }
                    .joined(separator: "; ")
            }
        }

        #expect(plans.count == 2)
        for (plan, index) in zip(plans, ["event_time", "reading_kind_time"]) {
            #expect(plan.contains("USING COVERING INDEX \(index)"), "\(plan)")
            #expect(!plan.contains("SCAN"), "\(plan)")
        }
    }

    // MARK: Helpers

    private func highWater() throws -> HighWater {
        try records.read { try log.highWater(in: $0) }
    }

    private func eventSeqs() throws -> [Int64] {
        try records.read { try Int64.fetchAll($0, sql: "SELECT seq FROM event ORDER BY seq") }
    }

    private func readingSeqs() throws -> [Int64] {
        try records.read { try Int64.fetchAll($0, sql: "SELECT seq FROM reading ORDER BY seq") }
    }

    private func note(_ event: Event, _ text: String) throws {
        try records.write { try $0.execute(sql: "INSERT INTO note VALUES (?, ?)", arguments: [event.id.uuidString, text]) }
    }

    private func note(_ reading: Reading, _ text: String) throws {
        try records.write { try $0.execute(sql: "INSERT INTO reading_note VALUES (?, ?)", arguments: [reading.seq, text]) }
    }

    /// The text of every dependent row, events' first.
    private func notes() throws -> [String] {
        try records.read { db in
            try String.fetchAll(db, sql: "SELECT text FROM note ORDER BY rowid")
                + String.fetchAll(db, sql: "SELECT text FROM reading_note ORDER BY rowid")
        }
    }
}
