import Foundation
import GRDB
import Platform
import Records

/// The one reader and writer of `weighed_record`: at most one record for each meal (13.4, 13.5).
public struct WeighedStore: Sendable {
    private let storage: Storage

    public init(storage: Storage) {
        self.storage = storage
    }

    /// Stores the record on its meal, in place of the one it had. Throws where the meal is not stored.
    public func save(_ record: WeighedRecord, in db: Database) throws {
        try db.execute(
            sql: """
                INSERT INTO weighed_record (meal, entered_at, database_edition, complete, foods) VALUES (?, ?, ?, ?, ?)
                ON CONFLICT (meal) DO UPDATE SET
                    entered_at = excluded.entered_at, database_edition = excluded.database_edition, complete = excluded.complete, foods = excluded.foods
                """,
            arguments: [record.meal.uuidString, record.enteredAt.milliseconds, record.databaseEdition, record.isComplete, try json(record.foods)]
        )
    }

    public func record(meal: UUID) throws -> WeighedRecord? {
        try storage.database.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM weighed_record WHERE meal = ?", arguments: [meal.uuidString]).flatMap(Self.record)
        }
    }

    /// Every record, complete and partial.
    func records(in db: Database) throws -> [WeighedRecord] {
        try Row.fetchAll(db, sql: "SELECT * FROM weighed_record ORDER BY meal").compactMap(Self.record)
    }

    private static func record(_ row: Row) throws -> WeighedRecord? {
        guard let meal = UUID(uuidString: row["meal"]) else { return nil }
        return WeighedRecord(
            meal: meal, enteredAt: Date(milliseconds: row["entered_at"]), databaseEdition: row["database_edition"],
            foods: try JSONDecoder().decode([WeighedRecord.Food].self, from: Data((row["foods"] as String).utf8))
        )
    }
}

extension WeighedStore: CollectedKindStore {
    public var kind: CollectedKind { .weighedRecords }

    public func summary() -> (count: Int, bytes: Int64) {
        storage.summary(of: "weighed_record", size: "octet_length(foods)")
    }

    /// The row went with the meal's event, by the cascade.
    public func delete(meal: UUID) {}

    public func deleteAll() throws {
        try storage.deleteAll(from: "weighed_record")
    }
}
