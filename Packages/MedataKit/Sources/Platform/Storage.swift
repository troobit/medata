import Foundation
import GRDB

/// The one database, and the directory that holds it and the files beside it (platform 1.1, 1.4).
public final class Storage: Sendable {
    public let database: DatabasePool

    /// Opens `medata.sqlite` in `directory`, which is `Application Support/Medata/` in the app.
    /// `schema` is every module's table-creating function. When the tables it creates differ from the
    /// stored ones, the stored data is discarded along with `meals/` and `developer/`.
    /// Throws when the database cannot be opened, and erases nothing in that case.
    public init(directory: URL, schema: [@Sendable (Database) throws -> Void]) throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: Self.protection)

        let file = directory.appending(path: "medata.sqlite")
        let isNew = !files.fileExists(atPath: file.path)
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        configuration.prepareDatabase { database in try database.execute(sql: "PRAGMA secure_delete = ON") }
        database = try DatabasePool(path: file.path, configuration: configuration)
        if isNew {
            try files.setAttributes(Self.protection, ofItemAtPath: file.path)
        }

        var migrator = DatabaseMigrator()
        migrator.eraseDatabaseOnSchemaChange = true
        migrator.registerMigration("schema") { database in
            for createTables in schema { try createTables(database) }
        }
        // The files refer to records that the migrator is about to erase.
        if try database.read(migrator.hasSchemaChanges) {
            try Self.empty(Self.meals(in: directory))
            try Self.empty(Self.developer(in: directory))
        }
        try migrator.migrate(database)

        try Self.createDeveloperDirectory(in: directory)
    }

    /// Meal artefacts, one folder per meal.
    static func meals(in directory: URL) -> URL { directory.appending(path: "meals") }

    /// What developer mode collects.
    static func developer(in directory: URL) -> URL { directory.appending(path: "developer") }

    /// Readable in the background once the device has been unlocked after a restart (platform 1.5).
    private static var protection: [FileAttributeKey: Any] {
        #if os(iOS)
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        #else
        [:]
        #endif
    }

    private static func empty(_ directory: URL) throws {
        let files = FileManager.default
        guard files.fileExists(atPath: directory.path) else { return }
        for item in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            try files.removeItem(at: item)
        }
    }

    /// `developer/` is left out of device backups (platform 2.6).
    private static func createDeveloperDirectory(in directory: URL) throws {
        var developer = developer(in: directory)
        try FileManager.default.createDirectory(at: developer, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try developer.setResourceValues(values)
    }
}
