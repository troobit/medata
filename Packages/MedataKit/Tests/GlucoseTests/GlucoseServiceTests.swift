import Foundation
import GRDB
import Records
import Synchronization
import Testing
import WidgetShared
@testable import Glucose

/// The glucose service: one current glucose, and the snapshot published at every change
/// (glucose 2.3, 7.5, 8.1, 8.3, 9.2, 10.2, 11.2).
@MainActor
final class GlucoseServiceTests {
    private let database: GlucoseDatabase
    private let suite = "GlucoseServiceTests-\(UUID())"
    private let defaults: UserDefaults
    private let container: URL
    private let reloads = Counter()
    /// A whole second, so every reading's time is exact.
    private let now = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))

    init() throws {
        database = try GlucoseDatabase()
        defaults = try #require(UserDefaults(suiteName: suite))
        container = database.directory.appending(path: "group/glucose", directoryHint: .isDirectory)
    }

    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: container.path)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func service() -> GlucoseService {
        GlucoseService(storage: database.storage, eventLog: database.log, defaults: defaults, container: container, log: database.lines.log) { [reloads] in
            reloads.add()
        }
    }

    private var reloadCount: Int { reloads.count }

    private func snapshot() throws -> GlucoseSnapshot {
        try #require(GlucoseSnapshot.read(from: container))
    }

    /// Waits for the reload that follows a change, then long enough to show that no second one came.
    private func expectOneReload(after count: Int, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<500 where reloadCount == count {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(150))
        #expect(reloadCount == count + 1, sourceLocation: sourceLocation)
    }

    private func points(_ readings: [Reading]) -> [GlucosePoint] {
        readings.sorted { ($0.time, $0.seq) < ($1.time, $1.seq) }.compactMap(GlucosePoint.init)
    }

    // MARK: Publishing (7.5, 10.2, 11.2)

    @Test func theSnapshotIsPublishedWhenTheServiceIsMade() throws {
        try database.ingest(.sensor, [cgm(6.2, at: now - minutes(1))])
        let service = service()
        #expect(reloadCount == 1)
        #expect(try snapshot().points == service.recent)
        #expect(service.recent.map(\.mmol) == [6.2])
    }

    @Test func aStoredAnEditedAndADeletedReadingEachPublishOnce() async throws {
        let service = service()
        #expect(try snapshot().points.isEmpty)

        var count = reloadCount
        try database.ingest(.sensor, [cgm(6.2, at: now - minutes(2)), cgm(6.4, at: now - minutes(1))])
        try await expectOneReload(after: count)
        #expect(try snapshot().points.map(\.mmol) == [6.2, 6.4])
        #expect(service.recent == points(try database.readings()))

        count = reloadCount
        var edited = try database.readings()[1]
        edited.value = 7.9
        try database.write { try database.log.update(edited, in: $0) }
        try await expectOneReload(after: count)
        #expect(try snapshot().points.map(\.mmol) == [6.2, 7.9])

        count = reloadCount
        try database.delete([edited.seq])
        try await expectOneReload(after: count)
        #expect(try snapshot().points.map(\.mmol) == [6.2])
        #expect(service.recent.map(\.mmol) == [6.2])
    }

    @Test func eachSnapshotWrittenIsALineWithItsPointCount() async throws {
        try database.ingest(.sensor, [cgm(6.2, at: now - minutes(2))])
        let service = service()
        let count = reloadCount
        try database.ingest(.sensor, [cgm(6.4, at: now - minutes(1))])
        try await expectOneReload(after: count)

        let lines = database.lines.info("snapshot_written").map { $0.replacing(/\ ms=[0-9]+$/, with: "") }
        #expect(lines == ["event=snapshot_written count=1", "event=snapshot_written count=2"])
        #expect(service.recent.count == 2)
        database.lines.expectFieldsOnly()
    }

    @Test func aSettingsChangePublishesOnceAndAltersNoReading() async throws {
        try database.ingest(.sensor, [cgm(6.2, at: now - minutes(2)), cgm(6.4, at: now - minutes(1))])
        let service = service()
        let before = try database.readings()

        var count = reloadCount
        service.settings.holdWindowMinutes = 25
        #expect(reloadCount == count + 1)
        #expect(try snapshot().holdWindowMinutes == 25)

        count = reloadCount
        service.settings.target = TargetRange(lower: 4.5, upper: 9.0)
        #expect(reloadCount == count + 1)
        #expect(try snapshot().target == TargetRange(lower: 4.5, upper: 9.0))

        count = reloadCount
        service.settings.cgmConnection = .sensor
        #expect(reloadCount == count + 1)
        #expect(try !snapshot().libreLinkUpSelected)

        // A value that is brought back to the one held changes nothing.
        count = reloadCount
        service.settings.holdWindowMinutes = 26
        #expect(reloadCount == count)

        try await Task.sleep(for: .milliseconds(150))
        #expect(reloadCount == count)
        #expect(try database.readings() == before)
        // The settings are stored for the next launch.
        #expect(GlucoseSettings(defaults: defaults) == service.settings)
    }

    @Test func theSnapshotHoldsTheLastThreeHoursAndTheLatestOfEachProvenanceOfAnyAge() async throws {
        try database.ingest(.appleHealth, [
            cgm(5.0, at: now - minutes(60 * 30)), cgm(5.1, at: now - minutes(60 * 24)),
            bgl(8.0, at: now - minutes(60 * 50), sample: UUID()), bgl(8.1, at: now - minutes(60 * 48), sample: UUID()),
        ])
        let service = service()
        // Nothing in the last three hours: the latest of each provenance, however old.
        #expect(service.recent.map(\.mmol) == [8.1, 5.1])

        let count = reloadCount
        try database.ingest(.libreLinkUp, [cgm(6.0, at: now - minutes(181)), cgm(6.2, at: now - minutes(179)), cgm(6.4, at: now - minutes(1))])
        try await expectOneReload(after: count)
        let snapshot = try snapshot()
        // The readings of the last three hours, and the latest `bgl` reading from before them.
        #expect(snapshot.points.map(\.mmol) == [8.1, 6.2, 6.4])
        #expect(snapshot.points == service.recent)
        #expect(snapshot.version == GlucoseSnapshot.currentVersion)
        #expect(snapshot.holdWindowMinutes == 15)
        #expect(snapshot.target == TargetRange(lower: 3.9, upper: 10.0))
        #expect(snapshot.libreLinkUpSelected)
        #expect(snapshot.cgmDeletedThrough == nil)

        // The widgets are told of a deletion, so none shows the reading again from its own fetch (7.5).
        let before = reloadCount
        try database.delete([try #require(service.recent.last?.seq)])
        try await expectOneReload(after: before)
        #expect(try self.snapshot().cgmDeletedThrough == now - minutes(1))
    }

    @Test func aFailedSnapshotWriteLeavesThePreviousFileInPlace() async throws {
        try database.ingest(.sensor, [cgm(6.2, at: now - minutes(2))])
        let service = service()
        let before = try snapshot()
        let count = reloadCount

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: container.path)
        try database.ingest(.sensor, [cgm(6.4, at: now - minutes(1))])
        for _ in 0..<500 where service.recent.count == 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        // The service has the reading; the file is the one before, and no refresh was asked for.
        #expect(service.recent.map(\.mmol) == [6.2, 6.4])
        #expect(try snapshot() == before)
        #expect(reloadCount == count)

        // The next change replaces it.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: container.path)
        service.settings.holdWindowMinutes = 20
        #expect(try snapshot().points.map(\.mmol) == [6.2, 6.4])
    }

    // MARK: Current glucose (8.1, 8.3, 7.5)

    @Test func bothFormsOfCurrentGiveWhatTheRulesGiveOverTheStoredReadings() async throws {
        try database.ingest(.appleHealth, [
            cgm(6.0, at: now - minutes(40)), cgm(6.5, at: now - minutes(25)), cgm(7.0, at: now - minutes(12)),
            bgl(9.4, at: now - minutes(10), sample: UUID()), cgm(8.0, at: now - minutes(2)),
            cgm(8.6, at: now + minutes(5)),
        ])
        let service = service()
        let stored = points(try database.readings())
        let hold = minutes(15)

        // Now: the meter reading is held, and the reading timed ahead does not count.
        let expected = GlucoseRules.currentGlucose(stored, holdWindow: hold, at: now)
        #expect(expected?.point.mmol == 9.4)
        #expect(expected?.trend != nil)
        #expect(service.current(at: now) == expected)
        #expect(try database.read { try service.current(at: now, in: $0) } == expected)

        // Past instants, the hold's last instant and the first after it, and the time ahead.
        for offset in [-60.0, -41, -40, -30, -12, -10, -5, 4.999, 5, 5.001, 6, 400] {
            let instant = now + minutes(offset)
            let expected = GlucoseRules.currentGlucose(stored, holdWindow: hold, at: instant)
            #expect(try database.read { try service.current(at: instant, in: $0) } == expected, "\(offset)")
        }
        #expect(try database.read { try service.current(at: now - minutes(60), in: $0) } == nil)

        // The hold window is the one set.
        service.settings.holdWindowMinutes = 5
        let short = GlucoseRules.currentGlucose(stored, holdWindow: minutes(5), at: now)
        #expect(short?.point.mmol == 8.0)
        #expect(service.current(at: now) == short)
        #expect(try database.read { try service.current(at: now, in: $0) } == short)
    }

    @Test func currentGlucoseAtAPastInstantReachesBackToTheLatestReadingOfAnyAge() throws {
        try database.ingest(.appleHealth, [bgl(7.0, at: now - minutes(60 * 100), sample: UUID())])
        let service = service()
        let current = try database.read { try service.current(at: now - minutes(60 * 20), in: $0) }
        #expect(current?.point.mmol == 7.0)
        #expect(current?.trend == nil)
        #expect(service.current(at: now)?.point.mmol == 7.0)
    }

    @Test func afterADeletionCurrentGlucoseIsWhatItWouldBeHadTheReadingNeverBeenStored() async throws {
        let others = [cgm(6.0, at: now - minutes(20)), cgm(7.5, at: now - minutes(8))]
        try database.ingest(.sensor, others)
        let service = service()
        let never = try database.read { try service.current(at: now, in: $0) }
        #expect(never?.point.mmol == 7.5)
        #expect(service.current(at: now) == never)

        var count = reloadCount
        try database.ingest(.appleHealth, [bgl(11.0, at: now - minutes(3), sample: UUID())])
        try await expectOneReload(after: count)
        #expect(service.current(at: now)?.point.mmol == 11.0)

        count = reloadCount
        let meter = try #require(try database.readings().last)
        try database.delete([meter.seq])
        try await expectOneReload(after: count)
        #expect(service.current(at: now) == never)
        #expect(try database.read { try service.current(at: now, in: $0) } == never)
        #expect(GlucoseRules.currentGlucose(try snapshot().points, holdWindow: minutes(15), at: now) == never)
    }

    // MARK: Disputed (2.3)

    @Test func theDisputedCountFollowsAMarkBeingSetAndAMarkedReadingBeingDeleted() async throws {
        // Both in one clock minute, whatever the time is now, so the second is refused (2.1).
        let first = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60 - minutes(2) + 10)
        try database.ingest(.appleHealth, [cgm(6.0, at: first)])
        let service = service()
        #expect(service.disputedCount == 0)

        try database.ingest(.appleHealth, [cgm(7.0, at: first + 5)])
        for _ in 0..<500 where service.disputedCount == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(service.disputedCount == 1)

        try database.delete(Set(try database.readings().map(\.seq)))
        for _ in 0..<500 where service.disputedCount == 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(service.disputedCount == 0)
    }
}

/// Counts the times the widgets were asked to refresh.
private final class Counter: Sendable {
    private let total = Mutex(0)

    var count: Int { total.withLock { $0 } }

    func add() {
        total.withLock { $0 += 1 }
    }
}
