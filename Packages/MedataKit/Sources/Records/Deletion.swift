import Foundation
import GRDB

/// Which records a deletion removes (records design, Deletion). A scope names rows of both
/// tables and carries no stream, so the filter has no part in it (10.6).
public enum DeletionScope: Sendable {
    /// Rows by `seq`: one row, or the marked rows. A row already gone is skipped.
    case rows(events: Set<Int64>, readings: Set<Int64>)
    /// Instants in `[from, to)` with `seq` no greater than `upTo` in each table.
    case dates(from: Date, to: Date, upTo: HighWater)
    /// Every row with `seq` no greater than `upTo` in each table.
    case all(upTo: HighWater)
}

/// The greatest `seq` issued in each table. `seq` only grows, so a record written after this was
/// read is above it and outside a scope that carries it (10.7).
public struct HighWater: Equatable, Sendable {
    public let event: Int64
    public let reading: Int64
}

extension EventLog {
    public func highWater(in db: Database) throws -> HighWater {
        func issued(_ table: String) throws -> Int64 {
            try Int64.fetchOne(db, sql: "SELECT seq FROM sqlite_sequence WHERE name = ?", arguments: [table]) ?? 0
        }
        return HighWater(event: try issued("event"), reading: try issued("reading"))
    }

    /// How many stored records the scope holds. A date scope is counted from `event_time` and
    /// `reading_kind_time` alone (10.12).
    public func count(_ scope: DeletionScope, in db: Database) throws -> Int {
        try filters(scope, in: db).reduce(0) { count, filter in
            count + (try Int.fetchOne(db, sql: Self.countSQL(filter), arguments: filter.arguments) ?? 0)
        }
    }

    /// Deletes the scope's rows from both tables and returns how many there were. What belongs
    /// to a row goes by the cascade its owner declared (10.8). Announced like any write.
    @discardableResult
    public func delete(_ scope: DeletionScope, in db: Database) throws -> Int {
        var touched = Touched()
        var count = 0
        for filter in try filters(scope, in: db) {
            let streams = try Row.fetchAll(
                db,
                sql: "SELECT \(filter.stream) AS stream, min(time) AS first, max(time) AS last FROM \(filter.table) WHERE \(filter.condition) GROUP BY 1",
                arguments: filter.arguments
            )
            for row in streams {
                touched.add([RecordStream(rawValue: row["stream"])], (row["first"] as Int64)...(row["last"] as Int64))
            }
            try db.execute(sql: "DELETE FROM \(filter.table) WHERE \(filter.condition)", arguments: filter.arguments)
            count += db.changesCount
        }
        announcer.note(touched, in: db)
        return count
    }

    /// The identities of the scope's events of one type: the meals whose files a deletion removes.
    public func ids(of type: EventType, in scope: DeletionScope, in db: Database) throws -> [UUID] {
        try filters(scope, in: db).filter { $0.table == "event" }.flatMap { filter in
            try String.fetchAll(
                db,
                sql: "SELECT id FROM event WHERE type = ? AND \(filter.condition)",
                arguments: [type.rawValue] + filter.arguments
            ).compactMap(UUID.init(uuidString:))
        }
    }

    /// The latest time among the scope's readings of one kind; nil when it holds none.
    public func latest(of kind: RecordStream, in scope: DeletionScope, in db: Database) throws -> Date? {
        try filters(scope, in: db).filter { $0.table == "reading" }.compactMap { filter in
            try Int64.fetchOne(
                db, sql: "SELECT max(time) FROM reading WHERE kind = ? AND \(filter.condition)", arguments: [kind.rawValue] + filter.arguments
            )
        }.max().map(Date.init(milliseconds:))
    }

    /// The `seq` of every record of a stream, read from its index; what `Select All` marks (10.2).
    public func seqs(in stream: RecordStream, in db: Database) throws -> Set<Int64> {
        let sql = stream.isReading ? "SELECT seq FROM reading WHERE kind = ?" : "SELECT seq FROM event WHERE type = ?"
        return try Int64.fetchSet(db, sql: sql, arguments: [stream.rawValue])
    }

    // MARK: Filters

    /// One `WHERE` condition on one table. The count, the deletion and the files to remove are
    /// all read through the same conditions, so what is counted is what is deleted.
    struct Filter {
        let table: String
        let condition: String
        let arguments: StatementArguments

        /// The column that names a row's stream.
        var stream: String { table == "event" ? "type" : "kind" }
    }

    static func countSQL(_ filter: Filter) -> String {
        "SELECT count(*) FROM \(filter.table) WHERE \(filter.condition)"
    }

    /// The scope as conditions, events first.
    func filters(_ scope: DeletionScope, in db: Database) throws -> [Filter] {
        switch scope {
        case .rows(let events, let readings):
            return Self.filters("event", seqs: events) + Self.filters("reading", seqs: readings)
        case .dates(let from, let to, let upTo):
            let times = [from.milliseconds, to.milliseconds]
            // Every stored kind is named, so the readings are found in `reading_kind_time`.
            let kinds = try storedKinds(in: db)
            let event = Filter(
                table: "event", condition: "time >= ? AND time < ? AND seq <= ?",
                arguments: StatementArguments(times + [upTo.event])
            )
            guard !kinds.isEmpty else { return [event] }
            return [event, Filter(
                table: "reading",
                condition: "kind IN (\(Self.marks(kinds.count))) AND time >= ? AND time < ? AND seq <= ?",
                arguments: StatementArguments(kinds) + StatementArguments(times + [upTo.reading])
            )]
        case .all(let upTo):
            return [
                Filter(table: "event", condition: "seq <= ?", arguments: [upTo.event]),
                Filter(table: "reading", condition: "seq <= ?", arguments: [upTo.reading]),
            ]
        }
    }

    /// Rows by `seq`, bound as one JSON array: `Select All` can mark more rows than a statement
    /// takes arguments.
    private static func filters(_ table: String, seqs: Set<Int64>) -> [Filter] {
        guard !seqs.isEmpty else { return [] }
        let array = "[" + seqs.map(String.init).joined(separator: ",") + "]"
        return [Filter(table: table, condition: "seq IN (SELECT value FROM json_each(?))", arguments: [array])]
    }
}
