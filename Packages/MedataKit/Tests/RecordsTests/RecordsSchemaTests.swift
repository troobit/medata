import Foundation
import GRDB
import Testing
@testable import Records

/// The tables Records creates, and how the database holding them is opened (records 1.1, 1.2).
struct RecordsSchemaTests {
    private let records: RecordsDatabase

    init() throws {
        records = try RecordsDatabase()
    }

    @Test func theTwoTablesAndThreeIndicesExist() throws {
        let names = try records.database.read { db in
            try String.fetchAll(db, sql: """
                SELECT name FROM sqlite_master
                WHERE type IN ('table', 'index') AND name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations'
                ORDER BY name
                """)
        }
        #expect(names == ["event", "event_stream_time", "event_time", "reading", "reading_kind_time"])
    }

    @Test func foreignKeysAndSecureDeleteAreOnForEveryConnection() throws {
        func pragmas(_ db: Database) throws -> [Int?] {
            [try Int.fetchOne(db, sql: "PRAGMA foreign_keys"), try Int.fetchOne(db, sql: "PRAGMA secure_delete")]
        }
        #expect(try records.database.read(pragmas) == [1, 1])
        #expect(try records.database.write(pragmas) == [1, 1])
    }

    /// 1.2: a type this build does not know fits the columns, so it needs no schema change.
    @Test func anEventOfAnUnknownTypeKindAndDetailKeyIsStoredAndSurvivesReopening() throws {
        let unknown = draft(
            EventType(rawValue: "sleep"), value: 7.5, kind: "nap", mark: "watch",
            detail: ["stages": .object(["deep": .number(1.5)]), "restless": .bool(true)]
        )
        let written = try records.insert(unknown)

        try records.reopen()
        let read = try records.database.read { try records.log.event(unknown.id, in: $0) }
        #expect(read == written)
        #expect(read?.type.rawValue == "sleep")
        #expect(read?.kind == "nap")
        #expect(read?.detail["stages"] == .object(["deep": .number(1.5)]))
        #expect(read?.detail["restless"] == .bool(true))
    }

    @Test func aReadingOfAnUnknownKindIsStoredAndSurvivesReopening() throws {
        let written = try records.insert([reading("ketone", value: 0.4, mark: "meter")])

        try records.reopen()
        let read = try records.database.read {
            try records.log.readings(kind: "ketone", from: base, to: base + 1, in: $0)
        }
        #expect(read == written)
    }

    @Test func aRowWithNoOptionalValueStoresNulls() throws {
        try records.insert(draft(.activity))
        let row = try #require(try records.database.read { try Row.fetchOne($0, sql: "SELECT * FROM event") })
        #expect(row["value"] as Double? == nil)
        #expect(row["kind"] as String? == nil)
        #expect(row["mark"] as String? == nil)
        #expect(row["detail"] as String? == nil)
    }
}
