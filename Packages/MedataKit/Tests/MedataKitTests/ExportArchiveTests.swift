import Foundation
import GRDB
import Platform
import Records
import SQLite3
import Synchronization
import Testing
@testable import MedataKit

/// `ExportArchive` against the real schema list in a temporary directory, opened with the Mac's own
/// `/usr/bin/unzip` and `/usr/bin/sqlite3` (records 12.1–12.8).
@MainActor
final class ExportArchiveTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "ExportArchiveTests-\(UUID())")
    private let t0 = Date(timeIntervalSince1970: 1_765_000_000)
    private let stamp = "abc1234-20261219-101500"
    private let storage: Storage
    private let log: EventLog
    private let artefacts: ArtefactStore
    private let exportDirectory: URL
    /// `UserDefaults` is not `Sendable`; the deinit removes the suite.
    nonisolated(unsafe) private let defaults: UserDefaults
    private let suite = "ExportArchiveTests-\(UUID())"

    init() throws {
        storage = try Storage(directory: directory.appending(path: "Medata"), schema: Schema.all + [Self.collected])
        log = EventLog(storage: storage, zone: { TimeZone(identifier: "Europe/Dublin")! })
        artefacts = ArtefactStore(directory: directory.appending(path: "Medata"))
        exportDirectory = directory.appending(path: "tmp/export", directoryHint: .isDirectory)
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    /// A table of the kind developer mode keeps, which the export must leave out (12.4).
    private nonisolated static func collected(_ db: Database) throws {
        try db.execute(sql: "CREATE TABLE collected (note TEXT NOT NULL)")
    }

    // MARK: Helpers

    private var presets: Presets { Presets(defaults: defaults) }

    private func archive(
        beforeCopy: @escaping @Sendable (Database) -> Void = { _ in }, afterCopy: @escaping @Sendable () async throws -> Void = {}
    ) -> ExportArchive {
        let presets = presets
        var archive = ExportArchive(
            log: log, artefacts: artefacts, settings: { presets.exportSettings }, directory: exportDirectory, stamp: stamp
        )
        archive.catalogue = SchemaCatalogue.tables.merging(["collected": .developer]) { $1 }
        archive.beforeCopy = beforeCopy
        archive.afterCopy = afterCopy
        return archive
    }

    @discardableResult
    private func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    @discardableResult
    private func event(_ type: EventType, value: Double = 30, detail: Detail = [:]) throws -> Event {
        try write { try log.insert(EventDraft(type: type, time: t0, value: value, mark: "manual", detail: detail), in: $0) }
    }

    /// A meal with two artefact files.
    private func meal() throws -> Event {
        let meal = try event(.meal, value: 40)
        try artefacts.write(Data("image \(meal.id)".utf8), meal: meal.id, name: "image.heic")
        try artefacts.write(Data("depth \(meal.id)".utf8), meal: meal.id, name: "depth.bin")
        return meal
    }

    /// Unzips the archive with `/usr/bin/unzip` and gives the one folder it holds.
    private func unzip(_ archive: URL) throws -> URL {
        let out = directory.appending(path: "unzipped-\(UUID())", directoryHint: .isDirectory)
        let result = try Self.run("/usr/bin/unzip", ["-q", archive.path, "-d", out.path])
        try #require(result.status == 0, "unzip: \(result.output)")
        let top = try FileManager.default.contentsOfDirectory(atPath: out.path)
        try #require(top.count == 1, "one folder at the top: \(top)")
        return out.appending(path: top[0], directoryHint: .isDirectory)
    }

    /// Rows from `/usr/bin/sqlite3`, one line each, columns joined by `|`.
    private func sqlite(_ database: URL, _ sql: String) throws -> [String] {
        let result = try Self.run("/usr/bin/sqlite3", ["-readonly", database.path, sql])
        try #require(result.status == 0, "sqlite3: \(result.output)")
        return result.output.split(separator: "\n").map(String.init)
    }

    /// Every file under `folder`, as paths relative to it.
    private func files(in folder: URL) -> Set<String> {
        let base = folder.standardizedFileURL.path + "/"
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        var files: Set<String> = []
        while let url = enumerator?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                files.insert(String(url.standardizedFileURL.path.dropFirst(base.count)))
            }
        }
        return files
    }

    nonisolated static func run(_ tool: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }

    // MARK: Contents (12.1–12.3)

    /// The archive is one zip holding a folder of the archive's name with the manifest, a database
    /// that `sqlite3` reads with every record and its zone, and each meal's files.
    @Test func theArchiveOpensWithUnzipAndItsDatabaseWithSQLite() async throws {
        let intake = try event(.intake, detail: ["protein_g": .number(6)])
        let meal = try meal()
        try write { try log.insert([ReadingDraft(time: t0, value: 6.2, kind: "cgm", mark: "libre")], in: $0) }
        let before = Date.now.addingTimeInterval(-1)

        let url = try await archive().build()

        let name = url.deletingPathExtension().lastPathComponent
        #expect(url.deletingLastPathComponent().standardizedFileURL == exportDirectory.standardizedFileURL)
        #expect(url.pathExtension == "zip")
        #expect(name.wholeMatch(of: /medata-export-\d{8}-\d{6}/) != nil, "\(name)")
        #expect(try Self.run("/usr/bin/unzip", ["-tq", url.path]).status == 0)

        let folder = try unzip(url)
        #expect(folder.lastPathComponent == name)
        #expect(files(in: folder) == [
            "manifest.json", "medata.sqlite", "meals/\(meal.id.uuidString)/image.heic", "meals/\(meal.id.uuidString)/depth.bin",
        ])
        #expect(try Data(contentsOf: folder.appending(path: "meals/\(meal.id.uuidString)/image.heic")) == Data("image \(meal.id)".utf8))

        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "manifest.json"))) as? [String: Any]
        #expect(manifest?["format"] as? Int == 1)
        #expect(manifest?["build"] as? String == stamp)
        let created = try Date((manifest?["created"] as? String) ?? "", strategy: .iso8601)
        #expect(created >= before && created <= .now)

        let database = folder.appending(path: "medata.sqlite")
        #expect(try sqlite(database, "PRAGMA integrity_check") == ["ok"])
        #expect(try sqlite(database, "PRAGMA journal_mode") == ["delete"])
        #expect(try sqlite(database, "SELECT id, type, zone, zone_offset, detail FROM event ORDER BY seq") == [
            "\(intake.id.uuidString)|intake|Europe/Dublin|\(intake.zoneOffset)|{\"protein_g\":6}",
            "\(meal.id.uuidString)|meal|Europe/Dublin|\(meal.zoneOffset)|",
        ])
        #expect(try sqlite(database, "SELECT value, kind, mark FROM reading") == ["6.2|cgm|libre"])
    }

    /// The presets, kept in `UserDefaults`, are rows of `exported_setting` as they stand when the
    /// archive is built (12.1).
    @Test func eachSettingIsInExportedSetting() async throws {
        let archive = archive()
        try presets.save(Preset(name: "Toast", carbs: 30, protein: 6))

        let url = try await archive.build()

        let rows = try sqlite(try unzip(url).appending(path: "medata.sqlite"), "SELECT owner, key, value FROM exported_setting")
        let expected = presets.exportSettings.map { "\($0.owner)|\($0.key)|\($0.value)" }
        #expect(rows == expected)
        #expect(rows.first?.contains("Toast") == true)
    }

    // MARK: What is left out (12.4)

    /// Neither a deleted record nor what developer mode collected is anywhere in the archive's bytes
    /// or in any file it holds; developer and internal tables are gone and `sqlite_sequence` is
    /// empty.
    @Test func aDeletedRecordAndWhatDeveloperModeCollectedLeaveNoTrace() async throws {
        let deleted = "deleted-\(UUID().uuidString)"
        let collected = "collected-\(UUID().uuidString)"
        let gone = try event(.intake, detail: ["note": .string(deleted)])
        try event(.intake)
        try write { db in
            // Many pages: SQLite's default `secure_delete = FAST` overwrites content inside a page but
            // not whole pages put on the free list, so only the copy's `VACUUM` removes these.
            for row in 0 ..< 500 {
                try db.execute(sql: "INSERT INTO collected (note) VALUES (?)", arguments: ["\(collected) \(row) \(String(repeating: "x", count: 100))"])
            }
            try log.delete(.rows(events: [gone.seq], readings: []), in: db)
        }

        let url = try await archive().build()

        let folder = try unzip(url)
        let everything = try [Data(contentsOf: url)] + files(in: folder).map { try Data(contentsOf: folder.appending(path: $0)) }
        for text in [deleted, collected] {
            #expect(everything.allSatisfy { $0.range(of: Data(text.utf8)) == nil }, "\(text) is not in the archive")
        }
        let database = folder.appending(path: "medata.sqlite")
        let tables = try sqlite(database, "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")
        #expect(tables == ["event", "exported_setting", "reading", "sqlite_sequence"])
        #expect(try sqlite(database, "SELECT COUNT(*) FROM sqlite_sequence") == ["0"])
        #expect(try sqlite(database, "SELECT COUNT(*) FROM event") == ["1"])
    }

    // MARK: One moment (12.5)

    /// A meal deleted after the copy is made is taken out of the copy and is not staged, whether
    /// its files are still there or already removed; a meal that stays keeps all its files.
    @Test func aMealDeletedDuringTheBuildIsAbsentWithItsFiles() async throws {
        let kept = try meal()
        let filesKept = try meal()
        let filesRemoved = try meal()
        let log = log
        let artefacts = artefacts
        let storage = storage

        let url = try await archive(afterCopy: {
            _ = try await storage.database.write { db in
                try log.delete(.rows(events: [filesKept.seq, filesRemoved.seq], readings: []), in: db)
            }
            try artefacts.deleteAll(meal: filesRemoved.id)
        }).build()

        let folder = try unzip(url)
        #expect(files(in: folder) == [
            "manifest.json", "medata.sqlite", "meals/\(kept.id.uuidString)/image.heic", "meals/\(kept.id.uuidString)/depth.bin",
        ])
        #expect(try sqlite(folder.appending(path: "medata.sqlite"), "SELECT id FROM event") == [kept.id.uuidString])
    }

    /// A write issued while the copy is being made returns before the copy is done, and the events
    /// it wrote in one transaction are both in the archive or both absent.
    @Test func aWriteDuringTheCopyReturnsBeforeItEndsAndIsWhollyInOrOut() async throws {
        try event(.intake)
        let log = log
        let storage = storage
        let t0 = t0
        let written = Mutex<[UUID]?>(nil)
        let writtenBeforeCopyEnded = Mutex(false)
        let write = OnFirstProgress {
            let ids = try? storage.database.write { db in
                try [EventType.meal, .insulin].map { type in
                    try log.insert(EventDraft(type: type, time: t0, value: 4, mark: "manual"), in: db).id
                }
            }
            written.withLock { $0 = ids }
        }

        let url = try await archive(
            beforeCopy: { db in write.install(on: db) },
            afterCopy: { writtenBeforeCopyEnded.withLock { $0 = written.withLock { $0 } != nil } }
        ).build()

        #expect(writtenBeforeCopyEnded.withLock { $0 }, "the write returned while the copy was being made")
        let ids = try #require(written.withLock { $0 })
        let archived = Set(try sqlite(try unzip(url).appending(path: "medata.sqlite"), "SELECT id FROM event"))
        let present = ids.filter { archived.contains($0.uuidString) }
        #expect(present.isEmpty || present.count == ids.count, "wholly in or out: \(present.count) of \(ids.count)")
        #expect(archived.count == 1 + present.count)
    }

    // MARK: Failure and leftovers (12.7, 12.8)

    @Test func aFailedBuildLeavesTheExportFolderEmpty() async throws {
        _ = try meal()
        struct Forced: Error {}

        await #expect(throws: Forced.self) { try await self.archive(afterCopy: { throw Forced() }).build() }

        let left = (try? FileManager.default.contentsOfDirectory(atPath: exportDirectory.path)) ?? []
        #expect(left.isEmpty, "\(left)")
    }

    @Test func removeDeletesTheArchive() async throws {
        let archive = archive()
        let url = try await archive.build()
        archive.remove(url)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func sweepRemovesALeftover() throws {
        let stage = exportDirectory.appending(path: "medata-export-20261219-101500", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        try Data("partial".utf8).write(to: stage.appending(path: "medata.sqlite"))
        try Data("archive".utf8).write(to: exportDirectory.appending(path: "medata-export-20261219-101400.zip"))

        archive().sweep()

        #expect(!FileManager.default.fileExists(atPath: exportDirectory.path))
    }

    /// The design's risk: the system's zip may not write an archive above 4 GB. A sparse 5 GiB file
    /// takes no disk space and zips to a few megabytes. About 20 seconds on the Mac.
    @Test nonisolated func aFolderAboveFourGigabytesZipsAndOpensWithUnzip() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ExportArchiveTests-large-\(UUID())", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stage = folder.appending(path: "medata-export-20261219-101500", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stage.appending(path: "meals/A"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: stage.appending(path: "manifest.json"))
        let large = stage.appending(path: "meals/A/large.bin")
        #expect(FileManager.default.createFile(atPath: large.path, contents: nil))
        let handle = try FileHandle(forWritingTo: large)
        let size: UInt64 = 5 * 1024 * 1024 * 1024
        try handle.truncate(atOffset: size)
        try handle.close()

        let archive = folder.appending(path: "medata-export-20261219-101500.zip")
        try ExportArchive.zip(stage, to: archive)

        #expect(try Self.run("/usr/bin/unzip", ["-tq", archive.path]).status == 0)
        let listing = try Self.run("/usr/bin/unzip", ["-l", archive.path]).output
        #expect(listing.contains("\(size)  ") && listing.contains("medata-export-20261219-101500/meals/A/large.bin"), "\(listing)")
    }
}

/// Runs an action once, from inside the first SQLite statement that makes progress on the
/// connection it is installed on: here, the copy of step 1.
private final class OnFirstProgress: Sendable {
    private let action: @Sendable () -> Void
    private let done = Mutex(false)

    init(_ action: @escaping @Sendable () -> Void) {
        self.action = action
    }

    func install(on db: Database) {
        // Unretained: the test holds the instance until the build returns.
        sqlite3_progress_handler(db.sqliteConnection, 1, { context in
            Unmanaged<OnFirstProgress>.fromOpaque(context!).takeUnretainedValue().run()
            return 0
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    private func run() {
        let first = done.withLock { done in
            defer { done = true }
            return !done
        }
        if first {
            action()
        }
    }
}
