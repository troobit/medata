import Foundation
import GRDB
import Testing
@testable import Platform

/// `Storage` against a temporary directory standing in for `Application Support/Medata/`
/// (platform 1.1, 1.4).
final class StorageTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "StorageTests-\(UUID())")

    private static let notes: @Sendable (Database) throws -> Void = { db in
        try db.execute(sql: "CREATE TABLE note (id INTEGER PRIMARY KEY, text TEXT NOT NULL)")
    }
    private static let tags: @Sendable (Database) throws -> Void = { db in
        try db.execute(sql: "CREATE TABLE tag (id INTEGER PRIMARY KEY)")
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func aFreshCreateMakesTheDatabaseWithItsTables() throws {
        let storage = try Storage(directory: directory, schema: [Self.notes])
        #expect(try storage.database.read { try $0.tableExists("note") })
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "medata.sqlite").path))
    }

    @Test func aReopenKeepsRows() throws {
        try openInsertAndClose("kept")
        let storage = try Storage(directory: directory, schema: [Self.notes])
        #expect(try storage.database.read { try String.fetchAll($0, sql: "SELECT text FROM note") } == ["kept"])
    }

    @Test func aChangedSchemaGivesAnEmptyDatabaseAndEmptiesMealsAndDeveloper() throws {
        try openInsertAndClose("gone")
        try writeFiles()

        let storage = try Storage(directory: directory, schema: [Self.notes, Self.tags])
        #expect(try storage.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM note") } == 0)
        #expect(try storage.database.read { try $0.tableExists("tag") })
        #expect(try contents(of: "meals").isEmpty)
        #expect(try contents(of: "developer").isEmpty)
    }

    @Test func anUnchangedSchemaLeavesMealsAndDeveloperAlone() throws {
        try openInsertAndClose("kept")
        try writeFiles()

        _ = try Storage(directory: directory, schema: [Self.notes])
        #expect(try contents(of: "meals") == [mealID.uuidString])
        #expect(try contents(of: "developer") == ["bundle.medatabundle"])
        #expect(try Data(contentsOf: directory.appending(path: "meals/\(mealID)/photo.heic")) == Data([1, 2, 3]))
    }

    /// Platform 2.6: what developer mode collects stays out of device backups.
    @Test func theDeveloperDirectoryIsCreatedExcludedFromBackupAndKeepsTheFlagWhenEmptied() throws {
        try openInsertAndClose("gone")
        #expect(try isExcludedFromBackup("developer"))

        try writeFiles()
        _ = try Storage(directory: directory, schema: [Self.notes, Self.tags])
        #expect(try contents(of: "developer").isEmpty)
        #expect(try isExcludedFromBackup("developer"))
        #expect(try !isExcludedFromBackup("."))
    }

    @Test func aFileThatCannotBeOpenedThrowsAndErasesNothing() throws {
        try writeFiles()
        let database = directory.appending(path: "medata.sqlite")
        let garbage = Data(repeating: 0xAB, count: 4096)
        try garbage.write(to: database)

        #expect(throws: (any Error).self) { try Storage(directory: directory, schema: [Self.notes]) }
        #expect(try Data(contentsOf: database) == garbage)
        #expect(try contents(of: "meals") == [mealID.uuidString])
        #expect(try contents(of: "developer") == ["bundle.medatabundle"])
    }

    @Test func everyConnectionHasForeignKeysAndSecureDeleteOnInWALMode() throws {
        let storage = try Storage(directory: directory, schema: [Self.notes])
        #expect(try storage.database.read(Self.foreignKeysAndSecureDelete) == [1, 1])
        #expect(try storage.database.write(Self.foreignKeysAndSecureDelete) == [1, 1])
        #expect(try storage.database.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") } == "wal")
    }

    private static func foreignKeysAndSecureDelete(_ db: Database) throws -> [Int?] {
        [try Int.fetchOne(db, sql: "PRAGMA foreign_keys"), try Int.fetchOne(db, sql: "PRAGMA secure_delete")]
    }

    #if os(macOS)
    @Test func theFileOpensAndReadsWithTheSQLiteCommandLineTool() throws {
        try openInsertAndClose("readable")

        let sqlite3 = Process()
        sqlite3.executableURL = URL(filePath: "/usr/bin/sqlite3")
        sqlite3.arguments = [directory.appending(path: "medata.sqlite").path, "SELECT text FROM note"]
        let output = Pipe()
        sqlite3.standardOutput = output
        try sqlite3.run()
        sqlite3.waitUntilExit()

        #expect(sqlite3.terminationStatus == 0)
        #expect(String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == "readable\n")
    }
    #endif

    // MARK: - Helpers

    private let mealID = UUID()

    /// Opens a `Storage` with the notes table, adds a note, and closes it, as the app does at exit.
    private func openInsertAndClose(_ text: String) throws {
        let storage = try Storage(directory: directory, schema: [Self.notes])
        try storage.database.write { try $0.execute(sql: "INSERT INTO note (text) VALUES (?)", arguments: [text]) }
        try storage.database.close()
    }

    /// A meal artefact and something developer mode collected, as their owners would write them.
    private func writeFiles() throws {
        let meal = directory.appending(path: "meals/\(mealID)")
        let developer = directory.appending(path: "developer")
        try FileManager.default.createDirectory(at: meal, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: developer, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: meal.appending(path: "photo.heic"))
        try Data([4, 5, 6]).write(to: developer.appending(path: "bundle.medatabundle"))
    }

    /// Read from a new URL, so no cached resource value is returned.
    private func isExcludedFromBackup(_ folder: String) throws -> Bool {
        let url = URL(filePath: directory.appending(path: folder).path)
        return try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
    }

    private func contents(of folder: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.appending(path: folder).path).sorted()
    }
}
