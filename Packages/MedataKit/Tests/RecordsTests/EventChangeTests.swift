import Foundation
import GRDB
import Testing
@testable import Records

/// What `EventLog.changes()` sends, and when (records 1.4, 1.5).
///
/// A subscriber's messages are buffered, so each test subscribes, writes, and then reads. To show
/// that nothing more was sent, a test writes one more thing and finds it is the next message.
struct EventChangeTests {
    private struct Failure: Error {}

    private let records: RecordsDatabase
    private var log: EventLog { records.log }

    init() throws {
        records = try RecordsDatabase()
    }

    @Test func aTransactionOfSeveralWritesYieldsOneChangeCoveringTheirStreamsAndSpan() async throws {
        var changes = log.changes().makeAsyncIterator()

        try records.write { db in
            try log.insert(draft(.intake, at: base + 0.0009), in: db)
            try log.insert(draft(.insulin, at: base - 600), in: db)
            try log.insert([reading(at: base + 300.5559), reading("bgl", at: base + 60)], in: db)
        }
        let change = try #require(await changes.next())
        #expect(change.streams == [.intake, .insulin, .cgm, .bgl])
        #expect(change.span == (base - 600)...ms(300_555))

        try records.insert(draft(.activity))
        #expect(await changes.next()?.streams == [.activity])
    }

    @Test func aRollbackYieldsNoChange() async throws {
        var changes = log.changes().makeAsyncIterator()

        #expect(throws: Failure.self) {
            try records.write { db in
                try log.insert(draft(.intake), in: db)
                try log.insert([reading()], in: db)
                throw Failure()
            }
        }
        #expect(try records.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM event") } == 0)

        // What the rolled-back transaction touched is not carried into the next one either.
        try records.insert(draft(.activity, at: base + 5))
        let change = try #require(await changes.next())
        #expect(change.streams == [.activity])
        #expect(change.span == (base + 5)...(base + 5))
    }

    @Test func eachTransactionYieldsItsOwnChange() async throws {
        var changes = log.changes().makeAsyncIterator()

        try records.insert(draft(.intake))
        try records.insert([reading(at: base + 60)])

        let first = try #require(await changes.next())
        #expect(first.streams == [.intake])
        #expect(first.span == base...base)
        let second = try #require(await changes.next())
        #expect(second.streams == [.cgm])
        #expect(second.span == (base + 60)...(base + 60))
    }

    /// A surface showing the day the record left must reload it, as must the one showing the day it joined.
    @Test func anUpdateCoversTheTimeTheRecordLeftAndTheTimeItMovedTo() async throws {
        var event = try records.insert(draft(.insulin, value: 12, kind: "bolus"))
        var reading = try #require(try records.insert([reading("bgl", at: base + 60, mark: "manual")]).first)
        var changes = log.changes().makeAsyncIterator()

        event.time = base - 86_400
        try records.write { try log.update(event, in: $0) }
        let eventChange = try #require(await changes.next())
        #expect(eventChange.streams == [.insulin])
        #expect(eventChange.span == (base - 86_400)...base)

        reading.time = base + 120
        try records.write { try log.update(reading, in: $0) }
        let readingChange = try #require(await changes.next())
        #expect(readingChange.streams == [.bgl])
        #expect(readingChange.span == (base + 60)...(base + 120))
    }

    /// A module that changes what a row shows without changing the event's columns announces it.
    @Test func touchAnnouncesTheEventsStreamAndTimeAndChangesNothing() async throws {
        let meal = try records.insert(draft(.meal, at: base - 30, value: 47))
        var changes = log.changes().makeAsyncIterator()

        try records.write { try log.touch(meal.id, in: $0) }
        let change = try #require(await changes.next())
        #expect(change.streams == [.meal])
        #expect(change.span == (base - 30)...(base - 30))
        #expect(try records.read { try log.event(meal.id, in: $0) } == meal)
    }

    @Test func aStreamIsNamedByAnEventsTypeAndAReadingsKindEvenWhenUnknown() async throws {
        var changes = log.changes().makeAsyncIterator()

        try records.write { db in
            try log.insert(draft(EventType(rawValue: "sleep")), in: db)
            try log.insert([reading("ketone")], in: db)
        }
        #expect(await changes.next()?.streams == [Records.Stream(rawValue: "sleep"), Records.Stream(rawValue: "ketone")])
    }

    @Test func everySubscriberReceivesEachChange() async throws {
        var first = log.changes().makeAsyncIterator()
        var second = log.changes().makeAsyncIterator()

        try records.insert(draft(.intake))
        #expect(await first.next()?.streams == [.intake])
        #expect(await second.next()?.streams == [.intake])
    }

    /// Every writer holds a copy of the one log; a subscriber of any copy hears them all.
    @Test func aCopyOfTheLogSendsToTheSameSubscribers() async throws {
        var changes = log.changes().makeAsyncIterator()
        let copy = log

        _ = try records.write { try copy.insert(draft(.insulin), in: $0) }
        #expect(await changes.next()?.streams == [.insulin])
    }

    @Test func aReadSendsNothing() async throws {
        try records.insert(draft(.intake))
        var changes = log.changes().makeAsyncIterator()

        try records.write { db in
            _ = try log.events(in: [.intake], from: base, to: base + 1, in: db)
            _ = try log.latestReading(kind: nil, before: base, in: db)
        }
        try records.insert(draft(.activity))
        #expect(await changes.next()?.streams == [.activity])
    }
}
