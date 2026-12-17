import Foundation
import GRDB
import Testing
@testable import Platform

private let schemaA: [@Sendable (Database) throws -> Void] = [
    { db in try db.execute(sql: "CREATE TABLE a (id INTEGER PRIMARY KEY, name TEXT NOT NULL)") }
]
private let schemaB: [@Sendable (Database) throws -> Void] = [
    { db in try db.execute(sql: "CREATE TABLE a (id INTEGER PRIMARY KEY, name TEXT NOT NULL, extra TEXT)") }
]

private func insertRow(_ storage: Storage) throws {
    try storage.database.write { db in try db.execute(sql: "INSERT INTO a (name) VALUES ('kept')") }
}

private func rowCount(_ storage: Storage) throws -> Int {
    try storage.database.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM a") ?? -1 }
}

/// Puts one file in `meals/` and one in `developer/`.
private func addFiles(to directory: URL) throws {
    for folder in ["meals", "developer"] {
        let nested = directory.appending(path: folder).appending(path: "nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data([1]).write(to: nested.appending(path: "file"))
    }
}

@Test func freshCreateMakesTheDatabaseFile() throws {
    let directory = temporaryDirectory()
    let storage = try Storage(directory: directory, schema: schemaA)

    #expect(FileManager.default.fileExists(atPath: directory.appending(path: "medata.sqlite").path))
    #expect(try rowCount(storage) == 0)
}

@Test func everyConnectionHasWalForeignKeysAndSecureDelete() throws {
    let storage = try Storage(directory: temporaryDirectory(), schema: schemaA)
    let pragmas: @Sendable (Database) throws -> [String] = { db in
        try ["journal_mode", "foreign_keys", "secure_delete"].map { pragma in
            try String.fetchOne(db, sql: "PRAGMA \(pragma)") ?? ""
        }
    }

    #expect(try storage.database.write(pragmas) == ["wal", "1", "1"])
    #expect(try storage.database.read(pragmas) == ["wal", "1", "1"])
}

@Test func reopenKeepsRows() throws {
    let directory = temporaryDirectory()
    do {
        try insertRow(Storage(directory: directory, schema: schemaA))
    }

    #expect(try rowCount(Storage(directory: directory, schema: schemaA)) == 1)
}

@Test func changedSchemaEmptiesTheDatabaseAndBothDirectories() throws {
    let directory = temporaryDirectory()
    do {
        try insertRow(Storage(directory: directory, schema: schemaA))
    }
    try addFiles(to: directory)

    let storage = try Storage(directory: directory, schema: schemaB)

    #expect(try rowCount(storage) == 0)
    #expect(try storage.database.read { db in try db.columns(in: "a").map(\.name) } == ["id", "name", "extra"])
    #expect(try contents(of: directory.appending(path: "meals")).isEmpty)
    #expect(try contents(of: directory.appending(path: "developer")).isEmpty)
}

@Test func unchangedSchemaLeavesBothDirectoriesAlone() throws {
    let directory = temporaryDirectory()
    do {
        try insertRow(Storage(directory: directory, schema: schemaA))
    }
    try addFiles(to: directory)

    _ = try Storage(directory: directory, schema: schemaA)

    #expect(try contents(of: directory.appending(path: "meals")) == ["nested"])
    #expect(try contents(of: directory.appending(path: "developer")) == ["nested"])
}

@Test func initThrowsAndErasesNothingWhenTheDatabaseCannotBeOpened() throws {
    let directory = temporaryDirectory()
    try addFiles(to: directory)
    // A folder where the database file should be: SQLite cannot open it.
    try FileManager.default.createDirectory(
        at: directory.appending(path: "medata.sqlite"), withIntermediateDirectories: true)

    #expect(throws: (any Error).self) { try Storage(directory: directory, schema: schemaB) }
    #expect(try contents(of: directory.appending(path: "meals")) == ["nested"])
    #expect(try contents(of: directory.appending(path: "developer")) == ["nested"])
}

@Test func sqlite3CommandLineToolReadsTheFile() throws {
    let directory = temporaryDirectory()
    let storage = try Storage(directory: directory, schema: schemaA)
    try insertRow(storage)

    let sqlite3 = Process()
    let output = Pipe()
    sqlite3.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    sqlite3.arguments = [directory.appending(path: "medata.sqlite").path, "SELECT name FROM a"]
    sqlite3.standardOutput = output
    try sqlite3.run()
    sqlite3.waitUntilExit()

    let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
    #expect(sqlite3.terminationStatus == 0)
    #expect(text == "kept\n")
}
