import Foundation
import GRDB
import Platform
import Testing
@testable import Records

/// The Records schema in a database in a temporary directory (1.1, 1.2; design, Data Models).
final class RecordsSchemaTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "RecordsSchemaTests-\(UUID())")

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func open() throws -> Storage {
        try Storage(directory: directory, schema: [RecordsSchema.create])
    }

    @Test func theTablesAndIndicesExist() throws {
        let storage = try open()
        try storage.database.read { db in
            #expect(try db.tableExists("event"))
            #expect(try db.tableExists("reading"))
            let event = try db.indexes(on: "event").reduce(into: [String: [String]]()) { $0[$1.name] = $1.columns }
            #expect(event["event_stream_time"] == ["type", "time", "seq", "value"])
            #expect(event["event_time"] == ["time", "seq"])
            let reading = try db.indexes(on: "reading").reduce(into: [String: [String]]()) { $0[$1.name] = $1.columns }
            #expect(reading["reading_kind_time"] == ["kind", "time", "seq", "value"])
        }
    }

    @Test func foreignKeysAndSecureDeleteAreOnForTheWriterAndAReader() throws {
        let storage = try open()
        let pragmas: @Sendable (Database) throws -> [Int?] = { db in
            [try Int.fetchOne(db, sql: "PRAGMA foreign_keys"), try Int.fetchOne(db, sql: "PRAGMA secure_delete")]
        }
        #expect(try storage.database.write(pragmas) == [1, 1])
        #expect(try storage.database.read(pragmas) == [1, 1])
    }

    /// 1.2: an event type, kind or detail key this build does not know is stored and kept.
    @Test func anUnknownTypeKindAndDetailKeySurviveReopening() throws {
        let draft = EventDraft(
            type: EventType(rawValue: "sleep"), time: Date(timeIntervalSince1970: 1_765_000_000), value: 7.5,
            kind: "deep", mark: "manual", detail: ["stages": .array([.string("rem"), .number(3)]), "rested": .bool(true)]
        )
        let storage = try open()
        let written = try storage.database.write { try EventLog(storage: storage).insert(draft, in: $0) }
        try storage.database.close()

        let reopened = try open()
        let read = try reopened.database.read { try EventLog(storage: reopened).event(draft.id, in: $0) }
        #expect(read == written)
        #expect(read?.type.rawValue == "sleep")
        #expect(read?.detail == draft.detail)
    }
}
