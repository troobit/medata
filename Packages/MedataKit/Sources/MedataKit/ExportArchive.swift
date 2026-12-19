import Foundation
import GRDB
import Platform
import Records

/// The export archive: one zip of the database at one moment, what belongs to each record, every
/// meal's artefact files and the settings kept outside the database (records 12.1–12.8; records
/// design, Export). It is built in `tmp/export/` and nowhere else.
public struct ExportArchive: Sendable {
    /// The archive's format, in its manifest (12.3).
    static let format = 1

    private let log: EventLog
    private let artefacts: ArtefactStore
    private let settings: @Sendable () -> [ExportSetting]
    private let directory: URL
    private let stamp: String
    private let logger = Log(category: "export")

    /// What each table holds; tests add a developer table.
    var catalogue = SchemaCatalogue.tables
    /// Given the connection that makes the copy, just before it does (tests).
    var beforeCopy: @Sendable (Database) -> Void = { _ in }
    /// Between the copy and the steps that change it (tests).
    var afterCopy: @Sendable () async throws -> Void = {}

    /// `settings` gives every module's settings kept outside the database, read as the archive is
    /// built. `stamp` is the build stamp the manifest names.
    public init(
        log: EventLog, artefacts: ArtefactStore, settings: @escaping @Sendable () -> [ExportSetting],
        directory: URL = .exportDirectory, stamp: String = BuildInfo.stamp
    ) {
        self.log = log
        self.artefacts = artefacts
        self.settings = settings
        self.directory = directory
        self.stamp = stamp
    }

    /// Builds the archive and gives its location, `tmp/export/medata-export-<YYYYMMDD-HHMMSS>.zip`.
    /// A throw leaves nothing in `tmp/export/` (12.8).
    public func build() async throws -> URL {
        let start = ContinuousClock.now
        do {
            let archive = try await make(created: .now)
            logger.info("export_built", .ms(since: start))
            return archive
        } catch {
            try? FileManager.default.removeItem(at: directory)
            let error = error as NSError
            logger.error("export_failed", .code("\(error.domain).\(error.code)"))
            throw error
        }
    }

    /// Removes the archive once the share has completed or been cancelled (12.7).
    public func remove(_ archive: URL) {
        do {
            try FileManager.default.removeItem(at: archive)
        } catch {
            logger.error("export_not_removed")
        }
    }

    /// Removes whatever an interrupted export left; called at every launch (12.7).
    public func sweep() {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            logger.error("export_not_removed")
        }
    }

    // MARK: Steps

    /// Steps 1 to 7 of the design. The staging folder takes the archive's name, since the zip holds
    /// it as its one top-level folder. After step 1 no step creates a missing parent folder, so a
    /// deletion that removes `tmp/export/` during the build makes it fail rather than leave a
    /// partial archive.
    private func make(created: Date) async throws -> URL {
        let files = FileManager.default
        // Nothing in it outlives the export it was made for.
        try? files.removeItem(at: directory)
        let name = "medata-export-\(Self.timestamp(created))"
        let stage = directory.appending(path: name, directoryHint: .isDirectory)
        try files.createDirectory(at: stage, withIntermediateDirectories: true)
        let path = stage.appending(path: "medata.sqlite").path

        try copyDatabase(to: path)
        try await afterCopy()
        try finishCopy(at: path, stage: stage)
        try writeManifest(created: created, in: stage)

        let archive = directory.appending(path: "\(name).zip")
        try Self.zip(stage, to: archive)
        try files.removeItem(at: stage)
        return archive
    }

    /// Step 1: the database at one read snapshot, made on a read-only connection of its own outside
    /// any transaction, where `VACUUM INTO` can run. It holds no free pages and no write-ahead log,
    /// and the writer does not wait for it (12.5).
    private func copyDatabase(to path: String) throws {
        var configuration = Configuration()
        configuration.readonly = true
        let source = try DatabaseQueue(path: log.storage.database.path, configuration: configuration)
        try source.inDatabase { db in
            beforeCopy(db)
            try db.execute(sql: "VACUUM INTO ?", arguments: [path])
        }
        try source.close()
    }

    /// Steps 2 to 5, on the copy. Synchronous, so GRDB's synchronous calls are the ones made.
    private func finishCopy(at path: String, stage: URL) throws {
        let copy = try DatabaseQueue(path: path)
        try copy.write { db in
            try dropUnexported(db)
            try writeSettings(db)
        }
        try stageMeals(of: copy, in: stage)
        try copy.inDatabase { db in
            // Content dropped from the copy is not left in its free pages (12.4).
            try db.execute(sql: "PRAGMA journal_mode = DELETE")
            try db.execute(sql: "VACUUM")
        }
        try copy.close()
    }

    /// Step 2: the tables of developer mode and of SQLite's and GRDB's bookkeeping go (12.4).
    /// SQLite does not let `sqlite_sequence` be dropped; it is emptied.
    private func dropUnexported(_ db: Database) throws {
        for (table, role) in catalogue where role == .developer || role == .internal {
            if table == "sqlite_sequence" {
                try db.execute(sql: "DELETE FROM sqlite_sequence")
            } else {
                try db.execute(sql: "DROP TABLE IF EXISTS \(table.quotedDatabaseIdentifier)")
            }
        }
    }

    /// Step 3: every module's settings kept in `UserDefaults`, as they stand now (12.1).
    private func writeSettings(_ db: Database) throws {
        try db.execute(sql: "CREATE TABLE exported_setting (owner TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL)")
        for setting in settings() {
            try db.execute(
                sql: "INSERT INTO exported_setting (owner, key, value) VALUES (?, ?, ?)",
                arguments: [setting.owner, setting.key, setting.value]
            )
        }
    }

    /// Step 4: hard-links each meal's files into the stage, then reads the live database. A meal
    /// that is gone, or whose files could not all be linked, is deleted from the copy, where the
    /// cascades run, and its staged folder removed. Files never change once written and a deletion
    /// removes the event before the files, so a meal still stored after its files are linked has
    /// all of them (12.5).
    private func stageMeals(of copy: DatabaseQueue, in stage: URL) throws {
        let files = FileManager.default
        let meals = try copy.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM event WHERE type = ?", arguments: [EventType.meal.rawValue])
        }.compactMap(UUID.init(uuidString:))
        guard !meals.isEmpty else { return }

        let folder = stage.appending(path: "meals", directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        var unlinked: [UUID] = []
        for meal in meals {
            let sources = artefacts.files(meal: meal)
            guard !sources.isEmpty else { continue }
            let target = folder.appending(path: meal.uuidString, directoryHint: .isDirectory)
            do {
                try files.createDirectory(at: target, withIntermediateDirectories: false)
                for source in sources {
                    try files.linkItem(at: source, to: target.appending(path: source.lastPathComponent))
                }
            } catch {
                logger.error("export_meal_not_staged", .id(meal))
                unlinked.append(meal)
            }
        }

        let stored = try log.storage.database.read { db in
            try Set(meals.filter { try log.event($0, in: db) != nil })
        }
        let dropped = unlinked + meals.filter { !stored.contains($0) }
        guard !dropped.isEmpty else { return }
        try copy.write { db in
            // Straight to the copy: `EventLog` would announce a change the live database did not make.
            for meal in dropped {
                try db.execute(sql: "DELETE FROM event WHERE id = ?", arguments: [meal.uuidString])
            }
        }
        for meal in dropped {
            let target = folder.appending(path: meal.uuidString, directoryHint: .isDirectory)
            if files.fileExists(atPath: target.path) {
                try files.removeItem(at: target)
            }
        }
    }

    /// Step 6: the format and the build that wrote the archive (12.3).
    private func writeManifest(created: Date, in stage: URL) throws {
        struct Manifest: Encodable {
            let format: Int
            let build: String
            let created: String
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let manifest = Manifest(format: Self.format, build: stamp, created: created.formatted(.iso8601))
        try encoder.encode(manifest).write(to: stage.appending(path: "manifest.json"), options: .withoutOverwriting)
    }

    /// Step 7: zips `folder` with the system's own zip, which writes Zip64 above 4 GB, to
    /// `archive`. The zip holds `folder` as its one top-level folder.
    static func zip(_ folder: URL, to archive: URL) throws {
        var coordinatorError: NSError?
        var moveError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinatorError) { zipped in
            // The zip is removed when this returns.
            do {
                try FileManager.default.moveItem(at: zipped, to: archive)
            } catch {
                moveError = error
            }
        }
        if let error = coordinatorError ?? moveError {
            throw error
        }
    }

    /// `YYYYMMDD-HHMMSS` in the device's zone, as the build stamp writes its time.
    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}
