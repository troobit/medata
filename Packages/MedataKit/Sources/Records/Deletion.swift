import Foundation
import GRDB

/// The rows a deletion removes (records design, Deletion). `.dates` and `.all` carry no stream, so
/// they act on every type whatever the filter (10.6).
public enum DeletionScope: Equatable, Sendable {
    /// Rows named by `seq`: one row, or the marked rows. A row already gone is skipped.
    case rows(events: Set<Int64>, readings: Set<Int64>)
    /// Rows with instants in `[from, to)` and a `seq` no greater than `upTo`'s for their table.
    case dates(from: Date, to: Date, upTo: HighWater)
    /// Every row with a `seq` no greater than `upTo`'s for its table.
    case all(upTo: HighWater)

    /// `.dates` from the start of the local day holding `from` to the end of the day holding
    /// `through` (10.4).
    public static func days(from: Date, through: Date, calendar: Calendar, upTo: HighWater) -> DeletionScope {
        .dates(from: calendar.day(containing: from).start, to: calendar.day(containing: through).end, upTo: upTo)
    }
}

/// The greatest `seq` stored in each table when a count was read. `seq` only grows
/// (`AUTOINCREMENT`), so a record written after the count is above it and outside the scope
/// (10.7).
public struct HighWater: Equatable, Sendable {
    public let event: Int64
    public let reading: Int64

    public init(event: Int64, reading: Int64) {
        self.event = event
        self.reading = reading
    }
}

extension EventLog {
    public func highWater(in db: Database) throws -> HighWater {
        HighWater(
            event: try Int64.fetchOne(db, sql: "SELECT COALESCE(MAX(seq), 0) FROM event") ?? 0,
            reading: try Int64.fetchOne(db, sql: "SELECT COALESCE(MAX(seq), 0) FROM reading") ?? 0
        )
    }

    /// The number of records in the scope, events and readings together (10.3–10.5).
    public func count(_ scope: DeletionScope, in db: Database) throws -> Int {
        try Self.countStatements(scope).reduce(0) { total, statement in
            total + (try Int.fetchOne(db, sql: statement.sql, arguments: statement.arguments) ?? 0)
        }
    }

    /// Every stored `seq` of the stream, from its index, for `Select All` (10.2).
    public func seqs(in stream: RecordStream, in db: Database) throws -> [Int64] {
        let sql = stream.isReading ? "SELECT seq FROM reading WHERE kind = ?" : "SELECT seq FROM event WHERE type = ?"
        return try Int64.fetchAll(db, sql: sql, arguments: [stream.rawValue])
    }

    /// The ids of the events of `type` in the scope, such as the meals whose files a deletion
    /// removes after it commits.
    public func ids(of type: EventType, in scope: DeletionScope, in db: Database) throws -> [UUID] {
        let filter = scope.eventFilter
        return try String.fetchAll(db, sql: "SELECT id FROM event WHERE type = ? AND \(filter.sql)", arguments: [type.rawValue] + filter.arguments)
            .compactMap(UUID.init(uuidString:))
    }

    /// Deletes the scope's rows from both tables and returns how many there were. Every row that
    /// belongs to one goes with it by its owner's `ON DELETE CASCADE` (10.8). The deletion is
    /// announced as one change, like any write (1.4); a throw leaves the caller's transaction to
    /// roll back with nothing announced (1.5, 10.11).
    @discardableResult
    public func delete(_ scope: DeletionScope, in db: Database) throws -> Int {
        guard let change = try change(deleting: scope, in: db) else { return 0 }
        announce(change, in: db)
        var deleted = 0
        for (table, filter) in [("reading", scope.readingFilter), ("event", scope.eventFilter)] {
            try db.execute(sql: "DELETE FROM \(table) WHERE \(filter.sql)", arguments: filter.arguments)
            // Rows the statement deleted itself; cascaded rows are not counted.
            deleted += db.changesCount
        }
        return deleted
    }

    /// The two counts, one per table, each answered from a covering index for `.dates`:
    /// `event_time` and `reading_kind_time` (10.12).
    static func countStatements(_ scope: DeletionScope) -> [(sql: String, arguments: StatementArguments)] {
        [("event", scope.eventFilter), ("reading", scope.readingFilter)].map { table, filter in
            ("SELECT COUNT(*) FROM \(table) WHERE \(filter.sql)", filter.arguments)
        }
    }

    /// The streams and the span of the times in the scope; nil when the scope holds no row.
    private func change(deleting scope: DeletionScope, in db: Database) throws -> EventChange? {
        var streams: Set<RecordStream> = []
        var times: [Date] = []
        for (table, column, filter) in [("event", "type", scope.eventFilter), ("reading", "kind", scope.readingFilter)] {
            let rows = try Row.fetchAll(db, sql: """
                SELECT \(column) AS stream, MIN(time) AS first, MAX(time) AS last FROM \(table)
                WHERE \(filter.sql) GROUP BY \(column)
                """, arguments: filter.arguments)
            for row in rows {
                streams.insert(RecordStream(rawValue: row["stream"]))
                times += [Date(milliseconds: row["first"]), Date(milliseconds: row["last"])]
            }
        }
        return times.isEmpty ? nil : EventChange(streams: streams, times: times)
    }
}

extension DeletionScope {
    struct Filter {
        let sql: String
        let arguments: StatementArguments
    }

    /// The `WHERE` clause that selects the scope's rows in `event`.
    var eventFilter: Filter {
        switch self {
        case .rows(let events, _):
            Self.seqs(events)
        case .dates(let from, let to, let upTo):
            Filter(sql: "time >= ? AND time < ? AND seq <= ?", arguments: [from.milliseconds, to.milliseconds, upTo.event])
        case .all(let upTo):
            Filter(sql: "seq <= ?", arguments: [upTo.event])
        }
    }

    /// The `WHERE` clause that selects the scope's rows in `reading`. A reading's kind is `cgm` or
    /// `bgl` (glucose); naming both lets `reading_kind_time` answer a date range, which it cannot
    /// do on `time` alone.
    var readingFilter: Filter {
        switch self {
        case .rows(_, let readings):
            Self.seqs(readings)
        case .dates(let from, let to, let upTo):
            Filter(
                sql: "kind IN ('bgl', 'cgm') AND time >= ? AND time < ? AND seq <= ?",
                arguments: [from.milliseconds, to.milliseconds, upTo.reading]
            )
        case .all(let upTo):
            Filter(sql: "seq <= ?", arguments: [upTo.reading])
        }
    }

    /// The rows whose `seq` is in `seqs`, passed as one JSON array: `Select All` can mark more rows
    /// than a statement takes arguments.
    private static func seqs(_ seqs: Set<Int64>) -> Filter {
        let array = "[" + seqs.map(String.init).joined(separator: ",") + "]"
        return Filter(sql: "seq IN (SELECT value FROM json_each(?))", arguments: [array])
    }
}
