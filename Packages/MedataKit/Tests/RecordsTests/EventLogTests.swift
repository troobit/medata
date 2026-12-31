import Foundation
import GRDB
import Testing
@testable import Records

/// Writing and reading events and readings (records 1.1, 1.3, 1.7, 8.2, 9.1).
struct EventLogTests {
    private let records: RecordsDatabase
    private var log: EventLog { records.log }

    init() throws {
        records = try RecordsDatabase()
    }

    // MARK: Instants (1.3)

    @Test func anEventsTimeIsFlooredToTheMillisecond() throws {
        let written = try records.insert(draft(.intake, at: base + 0.1239))
        #expect(written.time == ms(123))
        #expect(try storedTimes("event") == [1_800_000_000_123])
    }

    @Test func aReadingsTimeIsFlooredToTheMillisecond() throws {
        let written = try records.insert([reading(at: base + 59.9999)])
        #expect(written.first?.time == ms(59_999))
        #expect(try storedTimes("reading") == [1_800_000_059_999])
    }

    @Test func aTimeBefore1970IsFlooredDownwards() throws {
        try records.insert(draft(.intake, at: Date(timeIntervalSince1970: -0.0005)))
        #expect(try storedTimes("event") == [-1])
    }

    /// A `Date` cannot hold every millisecond exactly; a stored time must still come back as itself,
    /// or each edit of a record would move it.
    @Test func everyWholeMillisecondIsStoredAsItself() throws {
        var generator = SystemRandomNumberGenerator()
        let counts = (0..<2000).map { _ in Int64.random(in: 0...4_102_444_800_000, using: &generator) }
        // As the log builds a time it read, and as any other code would build one from a count.
        let drafts = counts.map { draft(.intake, at: Date(milliseconds: $0)) }
            + counts.map { draft(.intake, at: Date(timeIntervalSince1970: Double($0) / 1000)) }
        try records.database.write { try log.insert(drafts, in: $0) }
        #expect(try storedTimes("event") == counts + counts)
    }

    @Test func anUpdateThatLeavesTheTimeAloneStoresTheSameTime() throws {
        var event = try records.insert(draft(.intake, at: ms(57), value: 30))
        event.value = 31
        try records.database.write { try log.update(event, in: $0) }
        #expect(try storedTimes("event") == [1_800_000_000_057])

        var reading = try #require(try records.insert([reading(at: ms(57))]).first)
        reading.value = 7
        try records.database.write { try log.update(reading, in: $0) }
        #expect(try storedTimes("reading") == [1_800_000_000_057])
    }

    // MARK: Zone (1.7)

    @Test func theZoneAndOffsetComeFromTheInjectedZone() throws {
        let event = try records.insert(draft(.intake))
        #expect(event.zone == "Asia/Kolkata")
        #expect(event.zoneOffset == 330)

        let reading = try #require(try records.insert([reading()]).first)
        #expect(reading.zone == "Asia/Kolkata")
        #expect(reading.zoneOffset == 330)

        let stored = try records.database.read { db in
            try Row.fetchAll(db, sql: "SELECT zone, zone_offset FROM event UNION ALL SELECT zone, zone_offset FROM reading")
        }
        #expect(stored.map { $0["zone"] as String } == ["Asia/Kolkata", "Asia/Kolkata"])
        #expect(stored.map { $0["zone_offset"] as Int } == [330, 330])
    }

    /// The phone has moved to another zone by the time the record is edited.
    @Test func theZoneAndOffsetSurviveAnUpdate() throws {
        let elsewhere = EventLog(storage: records.storage, zone: { TimeZone(identifier: "America/Phoenix")! })

        var event = try records.insert(draft(.intake, value: 30))
        event.value = 45
        event.time = base - 3600
        try records.database.write { try elsewhere.update(event, in: $0) }
        let readEvent = try #require(try records.database.read { try log.event(event.id, in: $0) })
        #expect(readEvent.value == 45)
        #expect(readEvent.zone == "Asia/Kolkata")
        #expect(readEvent.zoneOffset == 330)

        var reading = try #require(try records.insert([reading("bgl", mark: "manual")]).first)
        reading.value = 9.1
        try records.database.write { try elsewhere.update(reading, in: $0) }
        let readReading = try #require(try records.database.read { try log.readings(kind: "bgl", from: base, to: base + 1, in: $0) }.first)
        #expect(readReading.value == 9.1)
        #expect(readReading.zone == "Asia/Kolkata")
        #expect(readReading.zoneOffset == 330)
    }

    // MARK: Update (8.2)

    @Test func anUpdateWritesTimeValueKindAndDetail() throws {
        var event = try records.insert(draft(.insulin, value: 12, kind: "bolus", mark: "manual", detail: ["product": .string("NovoRapid")]))
        event.time = base - 60
        event.value = 14
        event.kind = "basal"
        event.detail["product"] = .string("Lantus")
        try records.database.write { try log.update(event, in: $0) }

        #expect(try records.database.read { try log.event(event.id, in: $0) } == event)
    }

    @Test func anUpdateCannotChangeTheMarkTheTypeOrTheZone() throws {
        let event = try records.insert(draft(.intake, value: 30, mark: "quick add"))
        let altered = Event(
            seq: event.seq, id: event.id, type: .meal, time: event.time, zone: "Europe/Dublin", zoneOffset: 0,
            value: 31, kind: nil, mark: "manual", detail: [:]
        )
        try records.database.write { try log.update(altered, in: $0) }

        let read = try #require(try records.database.read { try log.event(event.id, in: $0) })
        #expect(read.value == 31)
        #expect(read.mark == "quick add")
        #expect(read.type == .intake)
        #expect(read.zone == "Asia/Kolkata")
    }

    @Test func aReadingUpdateWritesTimeAndValueAndCannotChangeKindOrMark() throws {
        let reading = try #require(try records.insert([reading("bgl", mark: "manual")]).first)
        let altered = Reading(
            seq: reading.seq, time: base - 60, value: 4.4, kind: "cgm", mark: "sensor", zone: "Europe/Dublin", zoneOffset: 0
        )
        try records.database.write { try log.update(altered, in: $0) }

        let read = try records.database.read { try log.readings(kind: nil, from: base - 3600, to: base + 1, in: $0) }
        #expect(read == [Reading(
            seq: reading.seq, time: base - 60, value: 4.4, kind: "bgl", mark: "manual", zone: "Asia/Kolkata", zoneOffset: 330
        )])
    }

    /// Another module's keys on the same event are kept by an edit that does not know them (dosing 9.5).
    @Test func detailKeysAnUpdateDoesNotKnowSurviveIt() throws {
        var event = try records.insert(draft(
            .insulin, value: 12, kind: "bolus", mark: "manual",
            detail: ["product": .string("NovoRapid"), "calculation": .object(["ratio": .number(8), "parts": .array([.number(1), .null])])]
        ))
        event.detail["product"] = .string("Fiasp")
        try records.database.write { try log.update(event, in: $0) }

        let read = try #require(try records.database.read { try log.event(event.id, in: $0) })
        #expect(read.detail["product"] == .string("Fiasp"))
        #expect(read.detail["calculation"] == .object(["ratio": .number(8), "parts": .array([.number(1), .null])]))
    }

    @Test func anUpdateOfARowThatIsGoneThrows() throws {
        let event = try records.insert(draft(.intake))
        let reading = try #require(try records.insert([reading()]).first)
        try records.database.write { db in
            try db.execute(sql: "DELETE FROM event; DELETE FROM reading")
        }
        #expect(throws: EventLogError.self) { try records.database.write { try log.update(event, in: $0) } }
        #expect(throws: EventLogError.self) { try records.database.write { try log.update(reading, in: $0) } }
        #expect(throws: EventLogError.self) { try records.database.write { try log.touch(event.id, in: $0) } }
    }

    // MARK: Identity (1.1)

    @Test func everyUUIDIsStoredAsItsUUIDStringText() throws {
        let event = try records.insert(draft(.meal))
        let row = try #require(try records.database.read { try Row.fetchOne($0, sql: "SELECT typeof(id) AS type, id FROM event") })
        #expect(row["type"] == "text")
        #expect(row["id"] == event.id.uuidString)
    }

    @Test func anEventIsFoundByItsIdentityAndAnUnknownIdentityFindsNone() throws {
        let event = try records.insert(draft(.meal, value: 47))
        #expect(try records.database.read { try log.event(event.id, in: $0) } == event)
        #expect(try records.database.read { try log.event(UUID(), in: $0) } == nil)
    }

    @Test func insertingAnIdentityTwiceThrows() throws {
        let first = draft(.meal)
        try records.insert(first)
        #expect(throws: DatabaseError.self) { try records.insert(first) }
    }

    @Test func seqIsNeverReused() throws {
        let first = try records.insert(draft(.intake))
        let firstReading = try #require(try records.insert([reading()]).first)
        try records.database.write { try $0.execute(sql: "DELETE FROM event; DELETE FROM reading") }

        #expect(try records.insert(draft(.intake)).seq > first.seq)
        #expect(try #require(try records.insert([reading()]).first).seq > firstReading.seq)
    }

    // MARK: Reads and order (9.1)

    @Test func sameInstantEventsReadInSeqOrder() throws {
        let later = try records.insert(draft(.insulin, at: base + 60))
        let first = try records.insert(draft(.intake))
        let second = try records.insert(draft(.insulin))
        let third = try records.insert(draft(.intake))

        let read = try records.database.read { try log.events(in: [.intake, .insulin], from: base, to: base + 61, in: $0) }
        #expect(read == [first, second, third, later])
        #expect(try records.database.read { try log.latest(in: .intake, before: base + 1, in: $0) } == third)
    }

    @Test func sameInstantReadingsReadInSeqOrder() throws {
        let written = try records.insert([reading(at: base + 60), reading("bgl"), reading(), reading("bgl")])

        let read = try records.database.read { try log.readings(kind: nil, from: base, to: base + 61, in: $0) }
        #expect(read == [written[1], written[2], written[3], written[0]])
        #expect(try records.database.read { try log.latestReading(kind: "bgl", before: base + 1, in: $0) } == written[3])
        #expect(try records.database.read { try log.latestReading(kind: nil, before: base + 1, in: $0) } == written[3])
    }

    @Test func eventsAreReadForTheirStreamsFromTheStartUpToButNotIncludingTheEnd() throws {
        try records.insert(draft(.intake, at: base - 0.001))
        let atStart = try records.insert(draft(.intake))
        try records.insert(draft(.insulin, at: base + 1))
        let inside = try records.insert(draft(.activity, at: base + 2))
        try records.insert(draft(.intake, at: base + 3))

        let read = try records.database.read { try log.events(in: [.intake, .activity], from: base, to: base + 3, in: $0) }
        #expect(read == [atStart, inside])
        #expect(try records.database.read { try log.events(in: [], from: base, to: base + 3, in: $0) }.isEmpty)
    }

    @Test func readingsAreReadForOneKindOrEveryKindFromTheStartUpToButNotIncludingTheEnd() throws {
        let written = try records.insert([
            reading(at: base - 0.001), reading(), reading("bgl", at: base + 1), reading(at: base + 2), reading(at: base + 3),
        ])

        #expect(try records.database.read { try log.readings(kind: "cgm", from: base, to: base + 3, in: $0) } == [written[1], written[3]])
        #expect(try records.database.read { try log.readings(kind: nil, from: base, to: base + 3, in: $0) } == Array(written[1...3]))
    }

    @Test func theLatestIsTheNewestBeforeTheGivenTimeInThatStream() throws {
        let intake = try records.insert(draft(.intake, at: base - 10))
        try records.insert(draft(.insulin, at: base - 5))
        try records.insert(draft(.intake))

        #expect(try records.database.read { try log.latest(in: .intake, before: base, in: $0) } == intake)
        #expect(try records.database.read { try log.latest(in: .intake, before: base - 10, in: $0) } == nil)
        #expect(try records.database.read { try log.latest(in: .activity, before: base + 60, in: $0) } == nil)
    }

    /// Lookup 3.4.
    @Test func theNewestIntakeHoldingATextIsFoundWhateverElseHoldsIt() throws {
        func holding(_ text: String) -> Detail { ["lookup": .array([.object(["asked": .string(text)])])] }
        func newest(_ text: String, where isWanted: (Event) -> Bool = { _ in true }) throws -> Event? {
            try records.read { try log.newestIntake(holding: "\"asked\":\"\(text)\"", in: $0, where: isWanted) }
        }
        let newer = try records.insert(draft(.intake, at: base + 5, detail: holding("pie")))
        let older = try records.insert(draft(.intake, detail: holding("pie")))
        try records.insert(draft(.intake, at: base + 6, detail: holding("apple pie")))
        try records.insert(draft(.meal, at: base + 7, detail: holding("pie")))
        try records.insert(draft(.intake, at: base + 8))

        #expect(try newest("pie") == newer)
        #expect(try newest("pie") { $0.id != newer.id } == older)
        #expect(try newest("cake") == nil)
        // The two signs that stand for any letter in SQL stand for themselves.
        #expect(try newest("p%") == nil && newest("p_e") == nil)
        let signs = try records.insert(draft(.intake, detail: holding("100%_")))
        #expect(try newest("100%_") == signs)
    }

    @Test func theLatestReadingIsTheNewestBeforeTheGivenTime() throws {
        let written = try records.insert([reading(at: base - 10), reading("bgl", at: base - 5), reading()])

        #expect(try records.database.read { try log.latestReading(kind: "cgm", before: base, in: $0) } == written[0])
        #expect(try records.database.read { try log.latestReading(kind: nil, before: base, in: $0) } == written[1])
        #expect(try records.database.read { try log.latestReading(kind: "cgm", before: base - 10, in: $0) } == nil)
    }

    @Test func insertingNoReadingsWritesNothing() throws {
        #expect(try records.insert([ReadingDraft]()).isEmpty)
        #expect(try storedTimes("reading").isEmpty)
    }

    private func storedTimes(_ table: String) throws -> [Int64] {
        try records.database.read { try Int64.fetchAll($0, sql: "SELECT time FROM \(table) ORDER BY seq") }
    }
}
