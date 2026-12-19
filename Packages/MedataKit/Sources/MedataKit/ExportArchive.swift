import Foundation
import GRDB
import Platform
import Records

/// The one archive of everything the user has recorded (records 12.1–12.8): a copy of the
/// database as it stood at one moment, every meal's files, and a manifest, zipped.
public struct ExportArchive: Sendable {
    /// The archive's format version, stated in its manifest (12.3).
    public static let format = 1

    private let storage: Storage
    private let artefacts: ArtefactStore
    private let settings: @Sendable () -> [ExportSetting]
    private let tables: [String: SchemaCatalogue.Category]
    private let exportDirectory: URL
    private let stamp: String
    private let log = Log(category: "export")
    /// Where a test steps in between the steps of a build.
    var hooks = Hooks()

    struct Hooks: Sendable {
        var copyWillStart: @Sendable () async throws -> Void = {}
        var copyDidEnd: @Sendable () async throws -> Void = {}
        var linksDidEnd: @Sendable () async throws -> Void = {}
    }

    /// `settings` gives what each module keeps outside the database (12.1); `tables` says which
    /// tables the archive leaves out.
    public init(
        storage: Storage, artefacts: ArtefactStore, settings: @escaping @Sendable () -> [ExportSetting],
        tables: [String: SchemaCatalogue.Category] = SchemaCatalogue.tables,
        exportDirectory: URL = RecordDeletion.exportDirectory, stamp: String = BuildInfo.stamp
    ) {
        self.storage = storage
        self.artefacts = artefacts
        self.settings = settings
        self.tables = tables
        self.exportDirectory = exportDirectory
        self.stamp = stamp
    }

    /// Builds `<export directory>/medata-export-<YYYYMMDD-HHMMSS>.zip`, which unpacks to one
    /// folder of that name. The export directory is emptied first, and any throw removes it, so
    /// no partial archive is left (12.8). No write waits for it (12.5).
    ///
    /// Only the staging folder is made with its parent. Every folder after it is made without, so
    /// a deletion that removes the export directory during the build makes the build throw rather
    /// than fill a new one.
    public func build() async throws -> URL {
        do {
            sweep()
            let name = "medata-export-\(Self.fileStamp(.now))"
            let stage = exportDirectory.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
            try await stageDatabase(in: stage)
            try writeManifest(in: stage)
            let archive = exportDirectory.appending(path: "\(name).zip")
            try Self.zip(stage, to: archive)
            try FileManager.default.removeItem(at: stage)
            return archive
        } catch {
            sweep()
            throw error
        }
    }

    /// Removes an archive once its share has completed or been cancelled (12.7).
    public func remove(_ archive: URL) {
        removeItem(at: archive)
    }

    /// Removes the export directory whole: what an interrupted export left. Called at every launch (12.7).
    public func sweep() {
        removeItem(at: exportDirectory)
    }

    /// Removes `url` where it exists. A failure is logged; the sweep at the next launch tries again.
    private func removeItem(at url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            let error = error as NSError
            log.error("export_not_removed", .code("\(error.domain).\(error.code)"))
        }
    }

    // MARK: Steps

    /// Steps 1 to 5 of the design: the copy of the database, without the tables that are not the
    /// user's records, with the settings kept outside it, and each meal's files beside it.
    private func stageDatabase(in stage: URL) async throws {
        let file = stage.appending(path: "medata.sqlite")
        try await hooks.copyWillStart()
        try await copyDatabase(to: file)
        try await hooks.copyDidEnd()

        let copy = try DatabaseQueue(path: file.path)
        let (tables, settings) = (tables, settings())
        let meals = try await copy.write { db in
            for (table, category) in tables where category == .developer || category == .internal {
                try db.execute(sql: "DROP TABLE IF EXISTS \"\(table)\"")
            }
            // The greatest `seq` ever issued would show that records were deleted (12.4). SQLite
            // does not let this table be dropped; emptied, it holds nothing.
            try db.execute(sql: "DELETE FROM sqlite_sequence")
            try db.execute(sql: "CREATE TABLE exported_setting (owner TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL)")
            for setting in settings {
                try db.execute(
                    sql: "INSERT INTO exported_setting (owner, key, value) VALUES (?, ?, ?)",
                    arguments: [setting.owner, setting.key, setting.value]
                )
            }
            return try String.fetchAll(db, sql: "SELECT id FROM event WHERE type = ?", arguments: [EventType.meal.rawValue])
        }

        let absent = try await linkFiles(of: meals.compactMap(UUID.init(uuidString:)), in: stage)
        try await copy.write { db in
            // The copy's own cascades remove what belonged to the meal.
            for meal in absent {
                try db.execute(sql: "DELETE FROM event WHERE id = ?", arguments: [meal.uuidString])
            }
        }
        // One plain file with nothing dropped or deleted left in it (12.2, 12.4).
        try await copy.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA journal_mode = DELETE")
            try db.execute(sql: "VACUUM")
        }
        try copy.close()
    }

    /// Step 1. `VACUUM INTO` writes the database as one read snapshot sees it, with no free pages
    /// and no write-ahead log. It cannot run inside a transaction, which a GRDB read opens, so it
    /// runs on a read-only connection of its own; the writer is not used and does not wait.
    private func copyDatabase(to file: URL) async throws {
        var configuration = Configuration()
        configuration.readonly = true
        let source = try DatabaseQueue(path: storage.database.path, configuration: configuration)
        try await source.writeWithoutTransaction { db in
            try db.execute(sql: "VACUUM INTO ?", arguments: [file.path])
        }
        try source.close()
    }

    /// Step 4. Links each meal's files into the staging folder, then reads which meals are still
    /// stored. A deletion removes a meal's event before its files and files never change, so a
    /// meal still stored after its files were linked has all of them. Returns the meals to take
    /// out of the copy: those gone, and those with a file that could not be linked; their staged
    /// folders are removed.
    private func linkFiles(of meals: [UUID], in stage: URL) async throws -> [UUID] {
        var failed: Set<UUID> = []
        var hasMealsFolder = false
        for meal in meals {
            let files = artefacts.files(meal: meal)
            guard !files.isEmpty else { continue }
            if !hasMealsFolder {
                try FileManager.default.createDirectory(
                    at: stage.appending(path: "meals", directoryHint: .isDirectory), withIntermediateDirectories: false
                )
                hasMealsFolder = true
            }
            do {
                let folder = Self.folder(of: meal, in: stage)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                for file in files {
                    try FileManager.default.linkItem(at: file, to: folder.appending(path: file.lastPathComponent))
                }
            } catch {
                failed.insert(meal)
            }
        }
        try await hooks.linksDidEnd()

        let stored = try await storage.database.read { db in
            try Set(String.fetchAll(db, sql: "SELECT id FROM event WHERE type = ?", arguments: [EventType.meal.rawValue]))
        }
        let absent = meals.filter { failed.contains($0) || !stored.contains($0.uuidString) }
        for meal in absent {
            let folder = Self.folder(of: meal, in: stage)
            if FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.removeItem(at: folder)
            }
        }
        return absent
    }

    /// Step 6.
    private func writeManifest(in stage: URL) throws {
        let manifest = Manifest(format: Self.format, build: stamp, created: Date.now.formatted(.iso8601))
        try JSONEncoder().encode(manifest).write(to: stage.appending(path: "manifest.json"))
    }

    private struct Manifest: Encodable {
        let format: Int
        let build: String
        let created: String
    }

    /// Step 7. The system's own zip of a folder; the archive holds the folder under its name.
    static func zip(_ folder: URL, to archive: URL) throws {
        var coordinationError: NSError?
        var moveError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { zipped in
            // The zip is removed when this returns, so it is moved out here.
            do {
                try FileManager.default.moveItem(at: zipped, to: archive)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError { throw error }
    }

    private static func folder(of meal: UUID, in stage: URL) -> URL {
        stage.appending(path: "meals/\(meal.uuidString)", directoryHint: .isDirectory)
    }

    /// `YYYYMMDD-HHMMSS` in the device's zone, as the build stamp writes a time.
    private static func fileStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}
