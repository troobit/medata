import Foundation
import GRDB
import Platform
import Records
import Synchronization
import Testing
@testable import Glucose
import WidgetShared

/// `GlucoseService`: current glucose for any instant, the observation and the snapshot it
/// publishes (glucose 2.3, 7.5, 8.1, 8.3, 9.2, 10.2, 11.2).
@MainActor
final class GlucoseServiceTests {
    private let db: GlucoseDatabase
    private let suite = "GlucoseServiceTests-\(UUID())"
    private let defaults: UserDefaults
    private let container: URL
    private let reloads = Counter()
    /// A whole millisecond of the real clock: the service reads the last 3 hours from it.
    private let now = Date(milliseconds: Date.now.milliseconds)

    init() throws {
        db = try GlucoseDatabase()
        defaults = try #require(UserDefaults(suiteName: suite))
        container = db.directory.appending(path: "group/glucose", directoryHint: .isDirectory)
    }

    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: container.path)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func makeService() -> GlucoseService {
        let reloads = reloads
        return GlucoseService(storage: db.storage, eventLog: db.log, defaults: defaults, container: container, log: db.lines.log) {
            reloads.add()
        }
    }

    private func ago(_ minutes: Double) -> Date {
        now.addingTimeInterval(-minutes * 60)
    }

    private var snapshot: GlucoseSnapshot? { GlucoseSnapshot.read(from: container) }

    // MARK: Publishing

    @Test func theSnapshotIsPublishedWhenTheServiceStarts() throws {
        try db.ingest(.sensor, [cgm(ago(1), 6.2)])
        let service = makeService()
        #expect(reloads.value == 1)
        #expect(snapshot?.points.map(\.mmol) == [6.2])
        #expect(service.recent.map(\.mmol) == [6.2])
    }

    @Test func aStoredAnEditedAndADeletedReadingEachPublishOnce() async throws {
        let service = makeService()
        #expect(reloads.value == 1)
        #expect(snapshot?.points == [])

        try db.ingest(.sensor, [cgm(ago(2), 6.2)])
        try await waitForReloads(2)
        #expect(snapshot?.points.map(\.mmol) == [6.2])

        let stored = try #require(try db.readings().first)
        var edited = stored
        edited.value = 7.4
        try db.write { try db.log.update(edited, in: $0) }
        try await waitForReloads(3)
        #expect(snapshot?.points.map(\.mmol) == [7.4])

        try db.write { try db.log.delete(.rows(events: [], readings: [stored.seq]), in: $0) }
        try await waitForReloads(4)
        #expect(snapshot?.points == [])
        #expect(service.recent == [])

        try await Task.sleep(for: .milliseconds(200))
        #expect(reloads.value == 4)
    }

    @Test func aSettingsChangePublishesOnceAndAltersNoReading() throws {
        try db.ingest(.sensor, [cgm(ago(2), 6.2)])
        let service = makeService()
        let readings = try db.everything()

        service.settings.target = TargetRange(lower: 4.5, upper: 8.0)
        #expect(reloads.value == 2)
        #expect(snapshot?.target == TargetRange(lower: 4.5, upper: 8.0))

        service.settings.holdWindowMinutes = 30
        #expect(reloads.value == 3)
        #expect(snapshot?.holdWindowMinutes == 30)
        #expect(try db.everything() == readings)
        // Kept for the next launch.
        #expect(GlucoseSettings.load(from: defaults) == service.settings)
    }

    @Test func aSettingsChangeIsClampedBeforeItIsKept() {
        let service = makeService()
        service.settings.holdWindowMinutes = 45
        service.settings.target = TargetRange(lower: 1.0, upper: 20.0)
        #expect(service.settings.holdWindowMinutes == 30)
        #expect(service.settings.target == TargetRange(lower: 3.0, upper: 15.0))
        #expect(snapshot?.holdWindowMinutes == 30)
    }

    @Test func theSnapshotHoldsTheLastThreeHoursAndTheLatestOfEachProvenance() throws {
        try db.ingest(.appleHealth, [cgm(ago(300), 5.0), bgl(ago(600), 4.0), bgl(ago(240), 4.4), cgm(ago(120), 6.0)])
        try db.ingest(.libreLinkUp, [cgm(ago(1), 7.0), cgm(ago(170), 5.5)])
        let service = makeService()

        // Older than 3 hours, only the latest bgl stays; the latest cgm is the newest reading.
        #expect(snapshot?.points.map(\.mmol) == [4.4, 5.5, 6.0, 7.0])
        #expect(snapshot?.points.map(\.provenance) == [.bgl, .cgm, .cgm, .cgm])
        #expect(snapshot?.points.allSatisfy { $0.seq != nil } == true)
        #expect(snapshot?.cgmDeliveredThrough == ago(1))
        #expect(snapshot?.libreLinkUpSelected == true)
        #expect(snapshot?.version == GlucoseSnapshot.currentVersion)

        service.settings.cgmConnection = .sensor
        #expect(snapshot?.libreLinkUpSelected == false)
    }

    @Test func theLatestCgmOfAnyAgeIsKept() throws {
        try db.ingest(.sensor, [cgm(ago(600), 5.0), cgm(ago(500), 5.1)])
        _ = makeService()
        #expect(snapshot?.points.map(\.mmol) == [5.1])
    }

    @Test func aFailedSnapshotWriteLeavesThePreviousFile() throws {
        try db.ingest(.sensor, [cgm(ago(2), 6.2)])
        let service = makeService()
        let before = try Data(contentsOf: container.appending(path: SharedContainer.snapshot))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: container.path)

        service.settings.holdWindowMinutes = 5

        #expect(try Data(contentsOf: container.appending(path: SharedContainer.snapshot)) == before)
        #expect(reloads.value == 1)
        // The next change after the cause is gone replaces it.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: container.path)
        service.settings.holdWindowMinutes = 10
        #expect(snapshot?.holdWindowMinutes == 10)
    }

    // MARK: Current glucose

    @Test func bothFormsOfCurrentGlucoseAgreeWithTheRulesNowAndInThePast() async throws {
        // A cgm reading a minute for five hours, rising and falling, and a bgl reading 5 minutes ago.
        let points = (0..<300).map { cgm(ago(Double($0)), 5.0 + Double(($0 * 7) % 40) / 10) }
        try db.ingest(.sensor, points)
        try db.ingest(.appleHealth, [bgl(ago(5), 9.9)])
        let service = makeService()
        let stored = try storedPoints()
        let hold = service.settings.holdWindow

        let expectedNow = GlucoseRules.currentGlucose(stored, holdWindow: hold, at: now)
        #expect(expectedNow?.point.provenance == .bgl)
        #expect(service.current(at: now) == expectedNow)
        #expect(try db.read { try service.current(at: now, in: $0) } == expectedNow)

        // Ten minutes ago, within the readings the service keeps; four hours ago, from the database.
        for minutes in [10.0, 240.0, 299.0, 400.0] {
            let instant = ago(minutes)
            let expected = GlucoseRules.currentGlucose(stored, holdWindow: hold, at: instant)
            #expect(try db.read { try service.current(at: instant, in: $0) } == expected, "\(minutes) minutes ago")
        }
        #expect(service.current(at: ago(10)) == GlucoseRules.currentGlucose(stored, holdWindow: hold, at: ago(10)))
        #expect(try db.read { try service.current(at: ago(400), in: $0) } == nil)
    }

    @Test func afterADeletionCurrentGlucoseIsAsIfTheReadingWasNeverStored() async throws {
        try db.ingest(.sensor, [cgm(ago(12), 6.0), cgm(ago(2), 6.5)])
        try db.ingest(.appleHealth, [bgl(ago(1), 9.9)])
        let service = makeService()
        let held = try #require(try db.readings().last)
        #expect(service.current(at: now)?.point.mmol == 9.9)

        try db.write { try db.log.delete(.rows(events: [], readings: [held.seq]), in: $0) }
        try await waitForReloads(2)

        let never = try GlucoseDatabase()
        try never.ingest(.sensor, [cgm(ago(12), 6.0), cgm(ago(2), 6.5)])
        let expected = GlucoseRules.currentGlucose(try never.readings().compactMap(GlucosePoint.init), holdWindow: 15 * 60, at: now)
        #expect(expected?.point.mmol == 6.5)
        #expect(service.current(at: now)?.point.mmol == expected?.point.mmol)
        #expect(service.current(at: now)?.trend == expected?.trend)
        #expect(try db.read { try service.current(at: now, in: $0) }?.point.mmol == 6.5)
    }

    @Test func theCurrentFormReadsTheHoldWindowAsSet() throws {
        try db.ingest(.sensor, [cgm(ago(1), 6.0)])
        try db.ingest(.appleHealth, [bgl(ago(20), 9.9)])
        let service = makeService()
        #expect(try db.read { try service.current(at: now, in: $0) }?.point.provenance == .cgm)
        service.settings.holdWindowMinutes = 25
        #expect(try db.read { try service.current(at: now, in: $0) }?.point.provenance == .bgl)
        #expect(service.current(at: now)?.point.provenance == .bgl)
    }

    // MARK: Disputed

    @Test func theDisputedCountFollowsAMarkAndItsReadingsDeletion() async throws {
        try db.ingest(.sensor, [cgm(ago(3), 6.0)])
        let service = makeService()
        #expect(service.disputedCount == 0)

        try db.ingest(.appleHealth, [cgm(ago(3).addingTimeInterval(5), 9.0)])
        try await waitForReloads(2)
        #expect(service.disputedCount == 1)

        let marked = try #require(try db.readings().first)
        try db.write { try db.log.delete(.rows(events: [], readings: [marked.seq]), in: $0) }
        try await waitForReloads(3)
        #expect(service.disputedCount == 0)
    }

    // MARK: Log lines (task 19)

    /// A deletion reaching the snapshot is read on the phone from this line.
    @Test func eachSnapshotWriteAndReloadRequestIsLoggedWithItsDuration() async throws {
        let service = makeService()
        try db.ingest(.sensor, [cgm(ago(2), 6.2)])
        try await waitForReloads(2)
        let stored = try #require(try db.readings().first)

        try db.write { try db.log.delete(.rows(events: [], readings: [stored.seq]), in: $0) }
        try await waitForReloads(3)
        #expect(service.recent.isEmpty)

        let published = db.lines.info("snapshot_published")
        #expect(published.count == 3)
        #expect(published.allSatisfy { $0.hasPrefix("event=snapshot_published ms=") })
        db.lines.expectLogFieldsOnly()
    }

    @Test func aFailedSnapshotWriteLogsNoPublishedLine() throws {
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: container.path)

        _ = makeService()

        #expect(db.lines.info("snapshot_published").isEmpty)
        #expect(reloads.value == 0)
    }

    // MARK: Helpers

    private func storedPoints() throws -> [GlucosePoint] {
        try db.readings().sorted { ($0.time, $0.seq) < ($1.time, $1.seq) }.compactMap(GlucosePoint.init)
    }

    /// Waits until the service has asked for `count` reloads in all, or fails after 5 seconds.
    private func waitForReloads(_ count: Int) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while reloads.value < count {
            guard ContinuousClock.now < deadline else {
                Issue.record("reloads \(reloads.value), expected \(count)")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(reloads.value == count)
    }
}

final class Counter: Sendable {
    private let count = Mutex(0)

    var value: Int { count.withLock { $0 } }

    func add() {
        count.withLock { $0 += 1 }
    }
}
