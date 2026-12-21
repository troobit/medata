import Foundation
import GRDB
import MedataKit
import Platform
import Records
import Testing
@testable import Dosing

/// Dosing's part of the export archive (dosing 13.4, 15.4, records 12.1): its four tables with their
/// rows, and its two settings. It is 13:00 UTC on 2027-01-15.
@MainActor
final class DosingExportTests {
    private static let tables = ["insulin_schedule_link", "dose_snapshot", "dose_snapshot_name", "low_dismissal"]

    private let suite = "DosingExportTests-\(UUID())"
    private let database: DosingDatabase
    private let settings: InsulinSettingsStore
    private let schedules: ScheduledDoseStore
    private let glucose = StubGlucose()
    private let clock = TestClock(at(0).instant)

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        database = try DosingDatabase(zone: .gmt)
        settings = InsulinSettingsStore(defaults: defaults)
        schedules = ScheduledDoseStore(
            storage: database.storage, log: database.log, settings: settings, defaults: defaults, now: { [clock] in clock.now }, zone: { .gmt }
        )
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    @Test func theArchiveHoldsDosingsTablesAndSettings() async throws {
        try await record()
        let archive = try await export()

        for table in Self.tables {
            let rows = try rows(table, in: archive)
            #expect(!rows.isEmpty, "\(table)")
            #expect(try rows == database.rows(table), "\(table)")
        }
        #expect(try exported("dosing.schedules", in: archive) == schedules.exportSettings()[0].value)
        let settings = try #require(try exported("dosing.settings", in: archive))
        #expect(settings == self.settings.exportSettings()[0].value)
        #expect(try JSONDecoder().decode(InsulinSettings.self, from: Data(settings.utf8)).target?.rawValue.raw == 60)
    }

    /// The `noeat` choice goes with its low's first reading, and a calculation with a reading it used.
    @Test func whatWentWithADeletedReadingIsNotInTheArchive() async throws {
        let (low, used) = try await record()
        try await database.delete(.rows(events: [], readings: [low.seq]))
        var archive = try await export()
        #expect(try rows("low_dismissal", in: archive).isEmpty)
        #expect(try rows("dose_snapshot", in: archive).count == 1)

        try await database.delete(.rows(events: [], readings: [used.seq]))
        archive = try await export()
        #expect(try rows("dose_snapshot", in: archive).isEmpty)
        #expect(try rows("dose_snapshot_name", in: archive).isEmpty)
        #expect(try rows("insulin_schedule_link", in: archive).count == 1, "the dose and its link stay")
    }

    // MARK: Helpers

    /// A low answered with `noeat`, a scheduled dose logged, and a bolus saved from the dose worked out
    /// for a meal and a reading. Gives the low's reading and the one the bolus used.
    @discardableResult
    private func record() async throws -> (low: Reading, used: Reading) {
        try settings.set(\.target, to: Tenths(raw: 60))
        try settings.set(\.sensitivities[.lunch], to: Tenths(raw: 20))
        let basal = ScheduledDose(minuteOfDay: 9 * 60, units: 15, kind: .basal, isOn: true)
        try schedules.add(basal)
        clock.now = at(13).instant

        let low = try database.insertReading(at: at(4, 10).instant, value: 3.4)
        try await LowDismissals(storage: database.storage).dismiss(UnansweredLow(firstReading: low.seq, time: low.time, lastReading: low.time))
        #expect(try schedules.log(Occurrence(schedule: basal.id, due: at(9).instant), at: clock.now))

        try database.insert(.meal, at: at(12, 50).instant, value: 60)
        let used = try database.insertReading(at: at(12, 55).instant, value: 12.4)
        glucose.reading = GlucoseReading(seq: used.seq, value: Tenths(raw: 124), time: used.time, provenance: .cgm)
        let loader = DoseContextLoader(log: database.log, sources: glucose.sources, settings: settings)
        let context = try database.read {
            try loadInsulinSheetContext($0, loader: loader, schedules: schedules, prefill: nil, now: LocalInstant(clock.now, in: .gmt))
        }
        _ = try await InsulinDoseSaver(schedules: schedules).save(
            NewInsulinDose(units: 9, kind: .bolus, time: clock.now), opening: context.opening(for: .bolus, markers: [], zone: .gmt), adjust: nil
        )
        return (low, used)
    }

    /// Builds the archive, unpacks it and opens its database.
    private func export() async throws -> DatabaseQueue {
        let directory = database.directory
        let archive = ExportArchive(
            storage: database.storage, artefacts: ArtefactStore(directory: directory),
            settings: { [settings, schedules] in settings.exportSettings() + schedules.exportSettings() },
            exportDirectory: directory.appending(path: "export", directoryHint: .isDirectory)
        )
        let zip = try await archive.build()
        let unpacked = directory.appending(path: "unpacked-\(UUID())", directoryHint: .isDirectory)
        let unzip = try Process.run(URL(filePath: "/usr/bin/unzip"), arguments: ["-q", zip.path, "-d", unpacked.path])
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)
        let root = unpacked.appending(path: zip.deletingPathExtension().lastPathComponent)
        return try DatabaseQueue(path: root.appending(path: "medata.sqlite").path)
    }

    /// The value of one of dosing's settings.
    private func exported(_ key: String, in archive: DatabaseQueue) throws -> String? {
        try archive.read { try String.fetchOne($0, sql: "SELECT value FROM exported_setting WHERE owner = 'dosing' AND key = ?", arguments: [key]) }
    }

    private func rows(_ table: String, in archive: DatabaseQueue) throws -> [String] {
        try archive.read { db in try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY 1, 2").map { "\($0)" } }
    }
}
