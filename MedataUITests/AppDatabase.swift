import SQLite3

/// The app's database in a test's own data directory, read through a connection of the test's own.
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

    private func integer(_ sql: String) throws -> Int64 {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW else {
            throw Unreadable()
        }
        return sqlite3_column_int64(statement, 0)
    }
}
