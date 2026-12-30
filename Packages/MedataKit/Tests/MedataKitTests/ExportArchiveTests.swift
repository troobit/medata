import Foundation
import GRDB
import Platform
import Records
import Synchronization
import Testing
@testable import MedataKit

/// `ExportArchive` (records 12.1–12.5, 12.7, 12.8). Each archive is opened with the system's own
/// `unzip` and `sqlite3`, as a user without Medata would open it.
final class ExportArchiveTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "ExportArchiveTests-\(UUID())")
    private let storage: Storage
    private let log: EventLog
    private let artefacts: ArtefactStore
    private var archive: ExportArchive
    private let time = Date(timeIntervalSince1970: 1_800_000_000)

    private var export: URL { directory.appending(path: "tmp/export", directoryHint: .isDirectory) }

    private static let settings = [
        ExportSetting(owner: "records", key: "records.presets", value: #"[{"carbs":30,"name":"Toast"}]"#),
        ExportSetting(owner: "dosing", key: "dosing.insulin", value: #"{"ratio":10}"#),
        ExportSetting(owner: "dosing", key: "dosing.scheduled", value: "[]"),
        ExportSetting(owner: "dosing", key: "dosing.noeat", value: "[]"),
        ExportSetting(owner: "glucose", key: "glucose.target", value: "4.0-8.0"),
        ExportSetting(owner: "glucose", key: "glucose.hold", value: "20"),
        ExportSetting(owner: "lookup", key: "lookup.settings", value: #"{"online":false,"useLocation":false}"#),
    ]

    init() throws {
        storage = try Storage(directory: directory, schema: Schema.all)
        log = EventLog(storage: storage)
        artefacts = ArtefactStore(directory: directory)
        archive = ExportArchive(
            storage: storage, artefacts: artefacts, settings: { Self.settings },
            exportDirectory: directory.appending(path: "tmp/export", directoryHint: .isDirectory), stamp: "abc1234-20261219-101500"
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Contents

    @Test func theArchiveOpensWithUnzipAndItsDatabaseWithSqlite3() async throws {
        let meal = try insert(.meal)
        try artefacts.write(Data("image".utf8), meal: meal.id, name: "rgb.heic")
        try artefacts.write(Data("depth".utf8), meal: meal.id, name: "depth.bin")
        try insert(.intake)
        try insertReadings(2)

        let url = try await archive.build()

        #expect(url.deletingLastPathComponent().standardizedFileURL == export.standardizedFileURL)
        #expect(url.lastPathComponent.wholeMatch(of: /medata-export-\d{8}-\d{6}\.zip/) != nil)
        // Only the archive is left of the build.
        #expect(try FileManager.default.contentsOfDirectory(atPath: export.path) == [url.lastPathComponent])

        let root = try unzip(url)
        #expect(try files(under: root) == ["manifest.json", "meals/\(meal.id)/depth.bin", "meals/\(meal.id)/rgb.heic", "medata.sqlite"])
        #expect(try Data(contentsOf: root.appending(path: "meals/\(meal.id)/rgb.heic")) == Data("image".utf8))
        #expect(try sqlite3(root, "PRAGMA integrity_check") == "ok")
        #expect(try sqlite3(root, "SELECT count(*) FROM event") == "2")
        #expect(try sqlite3(root, "SELECT count(*) FROM reading") == "2")
        #expect(try sqlite3(root, "SELECT zone || ' ' || zone_offset FROM event WHERE id = '\(meal.id)'") == "\(meal.zone) \(meal.zoneOffset)")
        #expect(try sqlite3(root, "PRAGMA journal_mode") == "delete")
    }

    @Test func theManifestHoldsTheFormatTheStampAndWhenItWasMade() async throws {
        let before = Date.now

        let root = try unzip(try await archive.build())

        let manifest = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: root.appending(path: "manifest.json"))) as? [String: Any]
        )
        #expect(Set(manifest.keys) == ["format", "build", "created"])
        #expect(manifest["format"] as? Int == 1)
        #expect(manifest["build"] as? String == "abc1234-20261219-101500")
        let text = try #require(manifest["created"] as? String)
        #expect(text.hasSuffix("Z"))
        let created = try #require(ISO8601DateFormatter().date(from: text))
        #expect(created >= before - 1 && created <= .now)
    }

    @Test func aDeletedEventsTextAndWhatDeveloperModeCollectedAreNowhereInTheArchive() async throws {
        let deleted = "zq-deleted-\(UUID().uuidString)"
        let collected = "zq-collected-\(UUID().uuidString)"
        let event = try insert(.intake, mark: deleted)
        try insert(.intake, mark: "zq-kept")
        let meal = try insert(.meal).id.uuidString
        try write { db in
            // A row in each of training's tables, joined as a recorded meal's are.
            try db.execute(
                sql: "INSERT INTO estimation_log VALUES (?, ?, 0, 'estimate', 40, 'oneView', 1, 'written', ?)", arguments: [meal, meal, collected]
            )
            try db.execute(sql: "INSERT INTO bundle VALUES (?, 1, ?, 0)", arguments: [meal, collected])
            try db.execute(sql: "INSERT INTO weighed_record VALUES (?, 0, 'edition', 1, ?)", arguments: [meal, collected])
            try log.delete(.rows(events: [event.seq], readings: []), in: db)
        }

        let url = try await archive.build()
        let root = try unzip(url)

        let tables = try sqlite3(root, "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name")
        #expect(tables.split(separator: "\n") == [
            "dose_snapshot", "dose_snapshot_name", "event", "exported_setting", "glucose_reading", "insulin_schedule_link", "low_dismissal",
            "meal", "meal_correction", "meal_factor", "meal_food", "meal_food_method", "meal_food_other", "meal_model", "meal_remote",
            "reading",
        ])
        var everything = try Data(contentsOf: url)
        for file in try files(under: root) {
            everything += try Data(contentsOf: root.appending(path: file))
        }
        #expect(!everything.contains(deleted))
        #expect(!everything.contains(collected))
        #expect(!everything.contains("grdb_migrations"))
        #expect(everything.contains("zq-kept"))
        #expect(try sqlite3(root, "SELECT count(*) FROM sqlite_sequence") == "0", "no seq ever issued is left to count")
    }

    @Test func eachSuppliedSettingIsInExportedSetting() async throws {
        let root = try unzip(try await archive.build())

        let rows = try sqlite3(root, "SELECT owner || '|' || key || '|' || value FROM exported_setting ORDER BY rowid")
        #expect(rows.split(separator: "\n").map(String.init) == Self.settings.map { "\($0.owner)|\($0.key)|\($0.value)" })
    }

    // MARK: One moment (12.5)

    @Test func aMealDeletedAfterTheCopyIsAbsentWithItsFiles() async throws {
        let deleted = try insert(.meal)
        let kept = try insert(.meal, at: time + 60)
        for meal in [deleted, kept] {
            try artefacts.write(Data("image".utf8), meal: meal.id, name: "rgb.heic")
        }
        let (storage, log, artefacts) = (storage, log, artefacts)
        archive.hooks.copyDidEnd = {
            _ = try await storage.database.write { try log.delete(.rows(events: [deleted.seq], readings: []), in: $0) }
            try artefacts.deleteAll(meal: deleted.id)
        }

        let root = try unzip(try await archive.build())

        #expect(try sqlite3(root, "SELECT id FROM event") == kept.id.uuidString)
        #expect(try files(under: root) == ["manifest.json", "meals/\(kept.id)/rgb.heic", "medata.sqlite"])
    }

    /// The files of a meal are removed after its event, so some may be gone while the event is still stored.
    @Test func aMealWhoseEventIsGoneOnceItsFilesAreLinkedIsAbsentWithItsFiles() async throws {
        let deleted = try insert(.meal)
        try artefacts.write(Data("image".utf8), meal: deleted.id, name: "rgb.heic")
        let (storage, log) = (storage, log)
        archive.hooks.linksDidEnd = {
            _ = try await storage.database.write { try log.delete(.rows(events: [deleted.seq], readings: []), in: $0) }
        }

        let root = try unzip(try await archive.build())

        #expect(try sqlite3(root, "SELECT count(*) FROM event") == "0")
        #expect(try files(under: root) == ["manifest.json", "medata.sqlite"])
    }

    @Test func aWriteDuringTheCopyDoesNotWaitForItAndItsEventIsWholeOrAbsent() async throws {
        // Enough rows that the copy takes far longer than a write.
        try await storage.database.write { db in
            try db.execute(sql: """
                INSERT INTO reading (time, value, kind, mark, zone, zone_offset)
                WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i < 999999)
                SELECT 1800000000000 + i * 60000, 6.2, 'cgm', 'sensor', 'Europe/Dublin', 0 FROM n
                """)
        }
        let (started, startedSignal) = AsyncStream.makeStream(of: Void.self)
        let copyEnded = Mutex(false)
        archive.hooks.copyWillStart = { startedSignal.yield() }
        archive.hooks.copyDidEnd = { copyEnded.withLock { $0 = true } }
        let (storage, log, artefacts, time) = (storage, log, artefacts, time)
        let late = Mutex<Event?>(nil)
        archive.hooks.linksDidEnd = {
            // A meal that arrives once the copy is made is not in the archive, nor are its files.
            let meal = try await storage.database.write { try log.insert(EventDraft(type: .meal, time: time, value: 2), in: $0) }
            try artefacts.write(Data("image".utf8), meal: meal.id, name: "rgb.heic")
            late.withLock { $0 = meal }
        }

        let archive = archive
        async let built = archive.build()
        for await _ in started { break }
        try await Task.sleep(for: .milliseconds(20))
        let during = try await storage.database.write { try log.insert(EventDraft(type: .intake, time: time, value: 30, mark: "manual"), in: $0) }
        let endedBeforeTheWriteReturned = copyEnded.withLock { $0 }
        let root = try unzip(try await built)

        #expect(!endedBeforeTheWriteReturned)
        let row = try sqlite3(root, "SELECT seq || '|' || type || '|' || time || '|' || value || '|' || mark FROM event WHERE id = '\(during.id)'")
        #expect(row.isEmpty || row == "\(during.seq)|intake|1800000000000|30.0|manual")
        let meal = try #require(late.withLock { $0 })
        #expect(try sqlite3(root, "SELECT count(*) FROM event WHERE id = '\(meal.id)'") == "0")
        #expect(try files(under: root) == ["manifest.json", "medata.sqlite"])
    }

    // MARK: Failure and leftovers (12.7, 12.8)

    @Test func aBuildThatFailsLeavesNoExportDirectory() async throws {
        let meal = try insert(.meal)
        try artefacts.write(Data("image".utf8), meal: meal.id, name: "rgb.heic")
        archive.hooks.linksDidEnd = { throw CocoaError(.fileWriteOutOfSpace) }

        let archive = archive
        await #expect(throws: CocoaError.self) {
            _ = try await archive.build()
        }

        #expect(!FileManager.default.fileExists(atPath: export.path))
    }

    /// A deletion removes the export directory after its commit. One that does so mid-build makes
    /// the build throw, and nothing is left.
    @Test func aBuildWhoseExportDirectoryIsRemovedMidBuildThrows() async throws {
        let export = export
        archive.hooks.copyDidEnd = { try FileManager.default.removeItem(at: export) }

        let archive = archive
        await #expect(throws: (any Error).self) {
            _ = try await archive.build()
        }

        #expect(!FileManager.default.fileExists(atPath: export.path))
    }

    @Test func aBuildEmptiesTheExportDirectoryFirst() async throws {
        let leftover = export.appending(path: "medata-export-20261219-101500.zip")
        try FileManager.default.createDirectory(at: export, withIntermediateDirectories: true)
        try Data("archive".utf8).write(to: leftover)

        let url = try await archive.build()

        #expect(try FileManager.default.contentsOfDirectory(atPath: export.path) == [url.lastPathComponent])
    }

    @Test func removeDeletesTheArchiveAndSweepClearsALeftover() async throws {
        let url = try await archive.build()
        archive.remove(url)
        #expect(!FileManager.default.fileExists(atPath: url.path))

        try FileManager.default.createDirectory(at: export.appending(path: "medata-export-20261219-101500"), withIntermediateDirectories: true)
        try Data("archive".utf8).write(to: export.appending(path: "medata-export-20261219-101500.zip"))
        archive.sweep()
        #expect(!FileManager.default.fileExists(atPath: export.path))

        // Nothing to sweep is not an error.
        archive.sweep()
    }

    /// The archive is written by the system's zip, which must manage more than 4 GB. It takes over
    /// a minute, so it runs only when asked for: `MEDATA_LARGE_EXPORT=1 swift test --filter fiveGigabytes`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MEDATA_LARGE_EXPORT"] != nil))
    func aStagingFolderOfFiveGigabytesZipsAndOpensWithUnzip() throws {
        let stage = directory.appending(path: "large/medata-export", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stage.appending(path: "meals"), withIntermediateDirectories: true)
        // Data that does not compress: one 64 MB file under 80 names.
        var block = Data(count: 64 << 20)
        block.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
        let first = stage.appending(path: "meals/0.bin")
        try block.write(to: first)
        for index in 1..<80 {
            try FileManager.default.linkItem(at: first, to: stage.appending(path: "meals/\(index).bin"))
        }
        let zip = directory.appending(path: "large/medata-export.zip")

        try ExportArchive.zip(stage, to: zip)

        let size = try #require(try FileManager.default.attributesOfItem(atPath: zip.path)[.size] as? Int)
        #expect(size > 5 << 30)
        _ = try run("/usr/bin/unzip", ["-tq", zip.path])
    }

    // MARK: Helpers

    /// The synchronous write, which an asynchronous test would otherwise have to await.
    private func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    @discardableResult
    private func insert(_ type: EventType, at time: Date? = nil, mark: String? = nil) throws -> Event {
        try storage.database.write { db in
            try log.insert(EventDraft(type: type, time: time ?? self.time, value: 1, mark: mark), in: db)
        }
    }

    private func insertReadings(_ count: Int) throws {
        _ = try storage.database.write { db in
            try log.insert((0..<count).map { ReadingDraft(time: time + Double($0) * 60, value: 6.2, kind: "cgm", mark: "sensor") }, in: db)
        }
    }

    /// Unpacks the archive with the system's `unzip` and returns the one folder it holds.
    private func unzip(_ archive: URL) throws -> URL {
        let unpacked = directory.appending(path: "unpacked-\(UUID())", directoryHint: .isDirectory)
        _ = try run("/usr/bin/unzip", ["-q", archive.path, "-d", unpacked.path])
        let folders = try FileManager.default.contentsOfDirectory(atPath: unpacked.path)
        #expect(folders == [archive.deletingPathExtension().lastPathComponent])
        return unpacked.appending(path: try #require(folders.first), directoryHint: .isDirectory)
    }

    /// The paths of every file under `root`, sorted.
    private func files(under root: URL) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: root.path)
            .filter { path in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: root.appending(path: path).path, isDirectory: &isDirectory) && !isDirectory.boolValue
            }
            .sorted()
    }

    private func sqlite3(_ root: URL, _ sql: String) throws -> String {
        try run("/usr/bin/sqlite3", [root.appending(path: "medata.sqlite").path, sql])
    }

    /// Runs a tool and returns what it printed; a failing exit status throws.
    private func run(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else { throw ToolFailure(text: text) }
        return text
    }
}

private struct ToolFailure: Error {
    let text: String
}

private extension Data {
    func contains(_ text: String) -> Bool {
        range(of: Data(text.utf8)) != nil
    }
}
