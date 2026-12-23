import SQLite3

/// The app's database in a test's own data directory, read, and for the Benchmark written, through a connection of the test's own.
final class AppDatabase {
    private struct Unreadable: Error {}

    private var database: OpaquePointer?

    init(directory: String) throws {
        guard sqlite3_open_v2("\(directory)/medata.sqlite", &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw Unreadable() }
    }

    deinit {
        sqlite3_close(database)
    }

    /// Moves on at each commit made through any other connection, so two equal answers say that
    /// nothing was written between them.
    func changes() throws -> Int64 {
        try integer("PRAGMA data_version")
    }

    func rows(in table: String) throws -> Int64 {
        try integer("SELECT count(*) FROM \(table)")
    }

    /// The first column of the first row, or nothing where there is no row or no value.
    func text(_ sql: String) throws -> String? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { throw Unreadable() }
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }

    /// Writes rows of the test's own. The app sees them at its next launch: it is told of no change
    /// made through another connection.
    func execute(_ sql: String) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw Unreadable() }
    }

    private func integer(_ sql: String) throws -> Int64 {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW else {
            throw Unreadable()
        }
        return sqlite3_column_int64(statement, 0)
    }
}
