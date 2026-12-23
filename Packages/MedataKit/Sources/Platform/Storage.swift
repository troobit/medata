import Foundation
import GRDB

public extension URL {
    /// `Application Support/Medata/` in the app's own container: the database, `meals/` and
    /// `developer/` (platform design, Data Models).
    static var medataDirectory: URL {
        .applicationSupportDirectory.appending(path: "Medata", directoryHint: .isDirectory)
    }
}

/// The one SQLite database that holds every record (platform 1.1, 1.4, 1.5).
public final class Storage: Sendable {
    public let database: DatabasePool
    /// `developer/`, where developer mode's collectors keep their files.
    public let developer: URL

    /// Opens `<directory>/medata.sqlite`, creating the directory and the file when absent, and
    /// creates the tables of `schema`. When `schema` differs from the stored one the database is
    /// erased and recreated, and `meals/` and `developer/` are emptied (Decision 3). Throws when
    /// the database cannot be opened, as before the device's first unlock, having erased nothing.
    ///
    /// Also creates `developer/`, where developer mode's collectors store, excluded from device
    /// backups (2.6).
    public init(directory: URL, schema: [@Sendable (Database) throws -> Void]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: Layout.protection)
        developer = directory.appending(path: Layout.developer, directoryHint: .isDirectory)
        let file = directory.appending(path: Layout.database)
        let isNew = !FileManager.default.fileExists(atPath: file.path)

        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        configuration.prepareDatabase { db in
            // Deleted content is overwritten, not left in free pages (set-wide Decision 4).
            try db.execute(sql: "PRAGMA secure_delete = ON")
        }
        database = try DatabasePool(path: file.path, configuration: configuration)
        if isNew, let protection = Layout.protection {
            try FileManager.default.setAttributes(protection, ofItemAtPath: file.path)
        }

        var migrator = DatabaseMigrator()
        migrator.eraseDatabaseOnSchemaChange = true
        migrator.registerMigration("schema") { db in
            for create in schema {
                try create(db)
            }
        }
        // The same check GRDB makes before it erases, read here to know that it will.
        let erases = try database.read(migrator.hasSchemaChanges)
        try migrator.migrate(database)
        if erases {
            // The files refer to records that no longer exist.
            try Self.empty(directory.appending(path: Layout.meals))
            try Self.empty(developer)
        }
        try Self.createExcludedFromBackup(developer)
    }

    private static func createExcludedFromBackup(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = folder
        try folder.setResourceValues(values)
    }

    /// Removes everything inside `folder` and keeps the folder, with its attributes.
    private static func empty(_ folder: URL) throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        for item in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            try FileManager.default.removeItem(at: item)
        }
    }
}

/// Names inside `Application Support/Medata/` (platform design, Data Models).
enum Layout {
    static let database = "medata.sqlite"
    static let meals = "meals"
    static let developer = "developer"

    /// Readable after the first unlock following a restart, so records that arrive in the
    /// background are stored (1.5). Set on the directory and on the database file; files made
    /// later in the directory, the WAL among them, take the directory's class. iOS only.
    static var protection: [FileAttributeKey: Any]? {
        #if os(iOS)
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        #else
        nil
        #endif
    }
}
