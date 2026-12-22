import Foundation
import GRDB
import Platform
import Records
import Testing
@testable import Dosing
@testable import MedataKit

/// Dosing's part of the export archive (dosing 15.4, design Data Models; records 12.1): its four
/// tables with their rows, and its settings and scheduled doses as `exported_setting` rows. The
/// archive is opened with the system's `unzip` and `sqlite3`.
final class DosingExportTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "DosingExportTests-\(UUID())")
    private let suite = "DosingExportTests-\(UUID())"
    private let storage: Storage
    private let log: EventLog
    private let settings: InsulinSettingsStore
    private let schedules: ScheduledDoseStore
    private let archive: ExportArchive
    private let time = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        storage = try Storage(directory: directory, schema: Schema.all)
        log = EventLog(storage: storage)
        let defaults = try #require(UserDefaults(suiteName: suite))
        let settings = InsulinSettingsStore(defaults: defaults)
        let schedules = ScheduledDoseStore(storage: storage, log: log, settings: settings, defaults: defaults)
        self.settings = settings
        self.schedules = schedules
        archive = ExportArchive(
            storage: storage, artefacts: ArtefactStore(directory: directory),
            settings: { settings.exportSettings() + schedules.exportSettings() },
            exportDirectory: directory.appending(path: "tmp/export", directoryHint: .isDirectory)
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    @Test func theArchiveHoldsTheFourTablesWithTheirRowsAndTheTwoSettings() async throws {
        let scene = try await scene()
        try settings.set(\.lookback, to: 12)

        let root = try unzip(try await archive.build())

        #expect(try sqlite3(root, "SELECT event_id || '|' || reading_seq FROM dose_snapshot") == "\(scene.dose)|\(scene.low)")
        #expect(try sqlite3(root, "SELECT snapshot_id || '|' || event_id FROM dose_snapshot_name") == "\(scene.dose)|\(scene.intake)")
        #expect(try sqlite3(root, "SELECT event_id || '|' || schedule_id || '|' || due FROM insulin_schedule_link") == "\(scene.dose)|\(scene.schedule)|1800000000000")
        // The `noeat` choice: the low's first reading and its time.
        #expect(try sqlite3(root, "SELECT reading_seq || '|' || time FROM low_dismissal") == "\(scene.low)|1800000000000")

        let rows = try sqlite3(root, "SELECT owner || '|' || key || '|' || value FROM exported_setting ORDER BY key")
        #expect(rows.split(separator: "\n").map(String.init) == [
            "dosing|dosing.schedules|\(try #require(schedules.exportSettings().first).value)",
            "dosing|dosing.settings|\(try #require(settings.exportSettings().first).value)",
        ])
        #expect(rows.contains(#""lookback":12"#))
        #expect(rows.contains(scene.schedule))
    }

    @Test func afterADeletedReadingItsNoEatRowAndTheSnapshotThatUsedItAreAbsent() async throws {
        let scene = try await scene()
        try await storage.database.write { [log] db in
            _ = try log.delete(.rows(events: [], readings: [scene.low]), in: db)
        }

        let root = try unzip(try await archive.build())

        #expect(try sqlite3(root, "SELECT count(*) FROM low_dismissal") == "0")
        #expect(try sqlite3(root, "SELECT count(*) FROM dose_snapshot") == "0")
        #expect(try sqlite3(root, "SELECT count(*) FROM dose_snapshot_name") == "0")
        // The dose the snapshot belonged to stays, with its link (13.4).
        #expect(try sqlite3(root, "SELECT count(*) FROM event WHERE id = '\(scene.dose)'") == "1")
        #expect(try sqlite3(root, "SELECT count(*) FROM insulin_schedule_link") == "1")
        #expect(try sqlite3(root, "SELECT count(*) FROM reading") == "1")
    }

    // MARK: Fixture

    private struct Scene {
        var dose: String, intake: String, schedule: String
        var low: Int64
    }

    /// A low reading with its `noeat` row and a later reading; a bolus logged against the first
    /// scheduled dose, with a snapshot that used the low reading and names an intake.
    private func scene() async throws -> Scene {
        let time = time
        let schedule = try #require(schedules.all().first).id
        let scene = try await storage.database.write { [log] db in
            _ = try log.insert([0, 300].map { ReadingDraft(time: time + $0, value: 3.4, kind: "cgm", mark: "sensor") }, in: db)
            let low = try #require(try Int64.fetchOne(db, sql: "SELECT min(seq) FROM reading"))
            let intake = try log.insert(EventDraft(type: .intake, time: time, value: 20), in: db).id.uuidString
            let dose = try log.insert(EventDraft(type: .insulin, time: time, value: 4, kind: "bolus"), in: db).id.uuidString
            try db.execute(
                sql: """
                    INSERT INTO dose_snapshot (event_id, reading_seq, rule_version, reference_time, suggested_units, working)
                    VALUES (?, ?, 1, 1800000000000, 4, '{}')
                    """,
                arguments: [dose, low]
            )
            try db.execute(sql: "INSERT INTO dose_snapshot_name (snapshot_id, event_id) VALUES (?, ?)", arguments: [dose, intake])
            try db.execute(
                sql: "INSERT INTO insulin_schedule_link (event_id, schedule_id, due) VALUES (?, ?, 1800000000000)",
                arguments: [dose, schedule.uuidString]
            )
            return Scene(dose: dose, intake: intake, schedule: schedule.uuidString, low: low)
        }
        try await NoEatStore(storage: storage).dismiss(UnansweredLow(firstReading: scene.low, time: time, lastReading: time, entryTime: time))
        return scene
    }

    /// Unpacks the archive with the system's `unzip` and returns the one folder it holds.
    private func unzip(_ archive: URL) throws -> URL {
        let unpacked = directory.appending(path: "unpacked-\(UUID())", directoryHint: .isDirectory)
        _ = try run("/usr/bin/unzip", ["-q", archive.path, "-d", unpacked.path])
        return unpacked.appending(path: archive.deletingPathExtension().lastPathComponent, directoryHint: .isDirectory)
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
        guard process.terminationStatus == 0 else { throw ToolFailed(text: text) }
        return text
    }
}

private struct ToolFailed: Error {
    let text: String
}
