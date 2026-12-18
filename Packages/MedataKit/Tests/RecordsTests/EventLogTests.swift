import Foundation
import GRDB
import Platform
import Testing
@testable import Records

/// `EventLog` against a database in a temporary directory (1.1, 1.3–1.5, 1.7, 8.2, 9.1).
final class EventLogTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "EventLogTests-\(UUID())")
    private let storage: Storage
    /// Writes in `Asia/Kolkata`, UTC+05:30 all year, so the stored offset is always 330.
    private let log: EventLog
    private let t0 = Date(timeIntervalSince1970: 1_765_000_000)

    init() throws {
        storage = try Storage(directory: directory, schema: [RecordsSchema.create])
        let kolkata = try #require(TimeZone(identifier: "Asia/Kolkata"))
        log = EventLog(storage: storage, zone: { kolkata })
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// GRDB's synchronous `write` and `read`, which an `async` test would otherwise not reach.
    @discardableResult
    private func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    private func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    private func draft(_ type: EventType = .intake, at time: Date, value: Double? = 30, detail: Detail = [:]) -> EventDraft {
        EventDraft(type: type, time: time, value: value, kind: nil, mark: "manual", detail: detail)
    }

    private func reading(_ kind: String = "bgl", at time: Date, value: Double = 6.2) -> ReadingDraft {
        ReadingDraft(time: time, value: value, kind: kind, mark: kind == "bgl" ? "manual" : "libre")
    }

    // MARK: Instants and zones (1.3, 1.7)

    @Test func timeIsStoredFlooredToTheMillisecond() throws {
        let time = Date(timeIntervalSince1970: 1_765_000_000.123_9)
        let floored = Date(milliseconds: 1_765_000_000_123)
        let event = try write { try log.insert(draft(at: time), in: $0) }
        let readings = try write { try log.insert([reading(at: time)], in: $0) }

        #expect(event.time == floored)
        #expect(readings.map(\.time) == [floored])
        let stored = try read { db in
            [try Int64.fetchOne(db, sql: "SELECT time FROM event"), try Int64.fetchOne(db, sql: "SELECT time FROM reading")]
        }
        #expect(stored == [1_765_000_000_123, 1_765_000_000_123])
        #expect(try read { try log.event(event.id, in: $0) } == event)
    }

    /// A time read and written again keeps its millisecond: seeded random instants from 2020 to 2050.
    @Test(arguments: [1, 2, 3]) func aWholeMillisecondSurvivesInsertReadAndUpdate(seed: Int) throws {
        var random = SplitMix64(seed: UInt64(seed))
        let instants = (0 ..< 2_000).map { _ in Int64.random(in: 1_577_836_800_000 ... 2_524_608_000_000, using: &random) }

        try write { db in
            try log.insert(instants.map { draft(at: Date(milliseconds: $0)) }, in: db)
            for event in try log.events(in: [.intake], from: .distantPast, to: .distantFuture, in: db) {
                try log.update(event, in: db)
            }
        }
        let stored = try read { try Int64.fetchAll($0, sql: "SELECT time FROM event ORDER BY seq") }
        #expect(stored == instants)
    }

    @Test func zoneAndOffsetComeFromTheInjectedZoneAndSurviveAnUpdate() throws {
        let event = try write { try log.insert(draft(at: t0), in: $0) }
        let stored = try #require(try write { try log.insert([reading(at: t0)], in: $0) }.first)
        #expect(event.zone == "Asia/Kolkata" && event.zoneOffset == 330)
        #expect(stored.zone == "Asia/Kolkata" && stored.zoneOffset == 330)

        // Changed through a log in another zone, from copies that claim another zone.
        let dublin = try #require(TimeZone(identifier: "Europe/Dublin"))
        let elsewhere = EventLog(storage: storage, zone: { dublin })
        let edited = Event(
            seq: event.seq, id: event.id, type: event.type, time: t0 - 60, zone: "Europe/Dublin", zoneOffset: 0,
            value: 40, kind: nil, mark: event.mark, detail: event.detail
        )
        let editedReading = Reading(
            seq: stored.seq, time: t0 - 60, value: 7.1, kind: stored.kind, mark: stored.mark, zone: "Europe/Dublin", zoneOffset: 0
        )
        try write { db in
            try elsewhere.update(edited, in: db)
            try elsewhere.update(editedReading, in: db)
        }

        let after = try #require(try read { try log.event(event.id, in: $0) })
        #expect(after.value == 40 && after.time == t0 - 60)
        #expect(after.zone == "Asia/Kolkata" && after.zoneOffset == 330)
        let afterReading = try #require(try read { try log.latestReading(kind: "bgl", before: t0, in: $0) })
        #expect(afterReading.value == 7.1 && afterReading.time == t0 - 60)
        #expect(afterReading.zone == "Asia/Kolkata" && afterReading.zoneOffset == 330)
    }

    // MARK: What an update may change (8.2)

    @Test func anUpdateCannotChangeTheMarkTypeOrSeq() throws {
        let event = try write { try log.insert(draft(at: t0), in: $0) }
        let stored = try #require(try write { try log.insert([reading(at: t0)], in: $0) }.first)

        let edited = Event(
            seq: event.seq + 100, id: event.id, type: .insulin, time: event.time, zone: event.zone, zoneOffset: event.zoneOffset,
            value: 12, kind: "bolus", mark: "quick add", detail: event.detail
        )
        let editedReading = Reading(
            seq: stored.seq, time: stored.time, value: 9.9, kind: "cgm", mark: "libre", zone: stored.zone, zoneOffset: stored.zoneOffset
        )
        try write { db in
            try log.update(edited, in: db)
            try log.update(editedReading, in: db)
        }

        let after = try #require(try read { try log.event(event.id, in: $0) })
        #expect(after.seq == event.seq && after.type == .intake && after.mark == "manual")
        #expect(after.value == 12 && after.kind == "bolus")
        let readings = try read { try log.readings(kind: nil, from: t0, to: t0 + 1, in: $0) }
        #expect(readings.map(\.kind) == ["bgl"] && readings.map(\.mark) == ["manual"] && readings.map(\.value) == [9.9])
    }

    @Test func detailKeysTheEditorDoesNotKnowSurviveAnUpdate() throws {
        // `plate_g` stands for a key another module wrote on the same event.
        let detail: Detail = ["protein_g": .number(10), "plate_g": .number(214), "foods": .array([.string("rice")])]
        var event = try write { try log.insert(draft(at: t0, detail: detail), in: $0) }

        event.time = t0 - 3600
        event.value = 45
        event.detail["protein_g"] = .number(12)
        try write { try log.update(event, in: $0) }

        let after = try read { try log.event(event.id, in: $0) }
        #expect(after == event)
        #expect(after?.detail["plate_g"] == .number(214))
        #expect(after?.detail["foods"] == .array([.string("rice")]))
    }

    @Test func anEmptyDetailIsStoredAsNull() throws {
        let event = try write { try log.insert(draft(at: t0), in: $0) }
        #expect(try read { try String.fetchOne($0, sql: "SELECT detail FROM event") } == nil)
        #expect(event.detail.isEmpty)
    }

    @Test func updatingOrTouchingARecordThatIsNotStoredThrows() throws {
        let event = try write { try log.insert(draft(at: t0), in: $0) }
        let missing = Event(
            seq: 0, id: UUID(), type: event.type, time: event.time, zone: event.zone, zoneOffset: event.zoneOffset,
            value: event.value, kind: nil, mark: event.mark, detail: [:]
        )
        let missingReading = Reading(seq: 999, time: t0, value: 5, kind: "bgl", mark: "manual", zone: "UTC", zoneOffset: 0)

        #expect(throws: RecordError.self) { try self.write { try self.log.update(missing, in: $0) } }
        #expect(throws: RecordError.self) { try self.write { try self.log.touch(missing.id, in: $0) } }
        #expect(throws: RecordError.self) { try self.write { try self.log.update(missingReading, in: $0) } }
        #expect(try read { try log.event(missing.id, in: $0) } == nil)
    }

    // MARK: Identities (design, Data flow)

    @Test func everyUUIDIsStoredAsItsUUIDString() throws {
        let event = try write { try log.insert(draft(at: t0), in: $0) }
        let row = try #require(try read { try Row.fetchOne($0, sql: "SELECT id, typeof(id) AS storage FROM event") })
        #expect(row["id"] as String? == event.id.uuidString)
        #expect(row["storage"] as String? == "text")
    }

    // MARK: Reads and order (9.1)

    @Test func rowsAtOneInstantReadInSeqOrderAfterEarlierTimes() throws {
        let later = try write { try log.insert(draft(at: t0 + 1), in: $0) }
        let same = try write { db in try (0 ..< 3).map { _ in try log.insert(draft(at: t0), in: db) } }

        let events = try read { try log.events(in: [.intake], from: t0, to: t0 + 2, in: $0) }
        #expect(events.map(\.seq) == same.map(\.seq) + [later.seq])
        #expect(try read { try log.latest(in: .intake, before: t0 + 1, in: $0) }?.seq == same.last?.seq)

        let laterReading = try write { try log.insert([reading(at: t0 + 1)], in: $0) }
        let sameReadings = try write { try log.insert([reading(at: t0), reading(at: t0), reading(at: t0)], in: $0) }
        let readings = try read { try log.readings(kind: "bgl", from: t0, to: t0 + 2, in: $0) }
        #expect(readings.map(\.seq) == sameReadings.map(\.seq) + laterReading.map(\.seq))
        #expect(try read { try log.latestReading(kind: "bgl", before: t0 + 1, in: $0) }?.seq == sameReadings.last?.seq)
    }

    @Test func rangeReadsAreHalfOpenAndFilterByStreamOrKind() throws {
        try write { db in
            try log.insert([
                draft(.intake, at: t0), draft(.insulin, at: t0 + 60), draft(.activity, at: t0 + 120), draft(.intake, at: t0 + 180),
            ], in: db)
            try log.insert([reading("cgm", at: t0), reading("bgl", at: t0 + 60), reading("cgm", at: t0 + 120)], in: db)
        }

        try read { db in
            let events = try log.events(in: [.intake, .insulin], from: t0, to: t0 + 180, in: db)
            #expect(events.map(\.type) == [.intake, .insulin] && events.map(\.time) == [t0, t0 + 60])
            #expect(try log.events(in: [], from: t0, to: t0 + 300, in: db).isEmpty)
            #expect(try log.latest(in: .intake, before: t0 + 180, in: db)?.time == t0)
            #expect(try log.latest(in: .intake, before: t0, in: db) == nil)

            #expect(try log.readings(kind: "cgm", from: t0, to: t0 + 120, in: db).map(\.time) == [t0])
            #expect(try log.readings(kind: nil, from: t0, to: t0 + 121, in: db).map(\.kind) == ["cgm", "bgl", "cgm"])
            #expect(try log.latestReading(kind: "cgm", before: t0 + 120, in: db)?.time == t0)
            #expect(try log.latestReading(kind: nil, before: t0 + 121, in: db)?.time == t0 + 120)
        }
    }

    // MARK: Changes (1.4, 1.5)

    @Test func aTransactionOfSeveralWritesYieldsOneChange() async throws {
        var changes = log.changes().makeAsyncIterator()
        try write { db in
            try log.insert(draft(.intake, at: t0 + 60), in: db)
            try log.insert([draft(.insulin, at: t0 + 120), draft(.activity, at: t0 + 30)], in: db)
            try log.insert([reading("cgm", at: t0 + 600)], in: db)
        }
        let first = await changes.next()
        #expect(first == EventChange(streams: [.intake, .insulin, .activity, .cgm], span: (t0 + 30) ... (t0 + 600)))

        try write { try log.insert(draft(.meal, at: t0), in: $0) }
        let second = await changes.next()
        #expect(second == EventChange(streams: [.meal], span: t0 ... t0))
    }

    @Test func aRolledBackTransactionYieldsNoChange() async throws {
        struct Rollback: Error {}
        var changes = log.changes().makeAsyncIterator()
        #expect(throws: Rollback.self) {
            try self.write { db in
                try self.log.insert(self.draft(.intake, at: self.t0), in: db)
                try self.log.insert([self.reading("cgm", at: self.t0)], in: db)
                throw Rollback()
            }
        }
        try write { try log.insert(draft(.meal, at: t0 + 60), in: $0) }

        let next = await changes.next()
        #expect(next == EventChange(streams: [.meal], span: (t0 + 60) ... (t0 + 60)))
        #expect(try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM event") } == 1)
        #expect(try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM reading") } == 0)
    }

    @Test func anUpdateCoversTheOldAndNewTimesAndATouchAnnouncesTheEvent() async throws {
        let event = try write { try log.insert(draft(.insulin, at: t0), in: $0) }
        let stored = try #require(try write { try log.insert([reading(at: t0)], in: $0) }.first)
        var changes = log.changes().makeAsyncIterator()

        var moved = event
        moved.time = t0 - 3600
        try write { try log.update(moved, in: $0) }
        let update = await changes.next()
        #expect(update == EventChange(streams: [.insulin], span: (t0 - 3600) ... t0))

        try write { try log.touch(event.id, in: $0) }
        let touch = await changes.next()
        #expect(touch == EventChange(streams: [.insulin], span: (t0 - 3600) ... (t0 - 3600)))

        var later = stored
        later.time = t0 + 60
        try write { try log.update(later, in: $0) }
        let readingUpdate = await changes.next()
        #expect(readingUpdate == EventChange(streams: [.bgl], span: t0 ... (t0 + 60)))
    }

    @Test func everySubscriberReceivesTheChange() async throws {
        var first = log.changes().makeAsyncIterator()
        var second = log.changes().makeAsyncIterator()
        try write { try log.insert(draft(at: t0), in: $0) }
        let a = await first.next()
        let b = await second.next()
        #expect(a == EventChange(streams: [.intake], span: t0 ... t0) && a == b)
    }
}
