import Estimation
import Foundation
import GRDB
import Platform
import Records

/// One row of the Estimation log's list (12.5).
public struct EstimationLogRow: Sendable, Equatable, Identifiable {
    /// The attempt's identity.
    public var id: UUID
    public var time: Date
    public var result: AttemptResult
    public var carbohydrate: Double?
}

/// The one reader and writer of `estimation_log`. `recorded` and `bundle` are both a column and a
/// member of the stored entry, and each change writes the two in one statement.
public struct EstimationLogStore: Sendable {
    private let storage: Storage

    public init(storage: Storage) {
        self.storage = storage
    }

    // MARK: Writing

    /// Writes the attempt's row, over the one `recordMeal` made where that ran first, and ties it
    /// to the attempt's meal where one is stored.
    public func insert(_ entry: EstimationLogEntry, in db: Database) throws {
        let attempt = entry.attempt.uuidString
        var entry = entry
        entry.recorded = try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM event WHERE id = ?)", arguments: [attempt]) ?? false
        // An upsert, not a replace: a replaced row would take its bundle's row with it.
        try db.execute(
            sql: """
                INSERT INTO estimation_log (attempt, meal, time, result, carbohydrate, path, models_bundled, bundle, entry)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (attempt) DO UPDATE SET
                    meal = excluded.meal, time = excluded.time, result = excluded.result, carbohydrate = excluded.carbohydrate,
                    path = excluded.path, models_bundled = excluded.models_bundled, bundle = excluded.bundle, entry = excluded.entry
                """,
            arguments: [
                attempt, entry.recorded ? attempt : nil, entry.time.milliseconds, entry.result.rawValue, entry.carbohydrate, entry.path.rawValue,
                entry.modelsBundled, entry.bundle.rawValue, try json(entry),
            ]
        )
    }

    /// Ties the attempt's row to its meal, which is stored, and says whether there was a row.
    @discardableResult
    public func setMeal(attempt: UUID, in db: Database) throws -> Bool {
        try db.execute(
            sql: "UPDATE estimation_log SET meal = attempt, entry = json_set(entry, '$.recorded', json('true')) WHERE attempt = ?",
            arguments: [attempt.uuidString]
        )
        return db.changesCount > 0
    }

    public func setBundle(_ state: BundleState, attempt: UUID, in db: Database) throws {
        try db.execute(
            sql: "UPDATE estimation_log SET bundle = ?1, entry = json_set(entry, '$.bundle', ?1) WHERE attempt = ?2",
            arguments: [state.rawValue, attempt.uuidString]
        )
    }

    /// Every bundle still pending is one the app's end cut short.
    func failPending(in db: Database) throws {
        try db.execute(
            sql: "UPDATE estimation_log SET bundle = ?1, entry = json_set(entry, '$.bundle', ?1) WHERE bundle = ?2",
            arguments: [BundleState.failed.rawValue, BundleState.pending.rawValue]
        )
    }

    // MARK: Reading

    public func entry(_ attempt: UUID) throws -> EstimationLogEntry? {
        let text = try storage.database.read {
            try String.fetchOne($0, sql: "SELECT entry FROM estimation_log WHERE attempt = ?", arguments: [attempt.uuidString])
        }
        return try text.map { try JSONDecoder().decode(EstimationLogEntry.self, from: Data($0.utf8)) }
    }

    /// What the completion rate reads of every attempt (14.3). Of the entry itself it reads one
    /// member, so a long log is not decoded for it.
    func outcomes(in db: Database) throws -> [AttemptOutcome] {
        try Row.fetchAll(
            db, sql: "SELECT path, result, models_bundled, json_extract(entry, '$.choosableMethods') AS choosable FROM estimation_log"
        ).compactMap { row in
            guard let path = CapturePath(rawValue: row["path"]), let result = AttemptResult(rawValue: row["result"]) else { return nil }
            return AttemptOutcome(
                path: path, modelsBundled: row["models_bundled"], result: result,
                choosable: try JSONDecoder().decode([String].self, from: Data((row["choosable"] as String).utf8))
            )
        }
    }

    /// The list, newest first, now and after each change (12.5).
    public func observe() -> some AsyncSequence<[EstimationLogRow], any Error> & Sendable {
        ValueObservation.tracking { db in
            try Row.fetchAll(db, sql: "SELECT attempt, time, result, carbohydrate FROM estimation_log ORDER BY time DESC, attempt").compactMap { row in
                guard let id = UUID(uuidString: row["attempt"]), let result = AttemptResult(rawValue: row["result"]) else { return nil }
                return EstimationLogRow(id: id, time: Date(milliseconds: row["time"]), result: result, carbohydrate: row["carbohydrate"])
            }
        }
        .removeDuplicates().values(in: storage.database)
    }
}

extension EstimationLogStore: CollectedKindStore {
    public var kind: CollectedKind { .logEntries }

    public func summary() -> (count: Int, bytes: Int64) {
        storage.summary(of: "estimation_log", size: "octet_length(entry)")
    }

    /// The row went with the meal's event, by the cascade.
    public func delete(meal: UUID) {}

    public func deleteAll() throws {
        try storage.deleteAll(from: "estimation_log")
    }
}
