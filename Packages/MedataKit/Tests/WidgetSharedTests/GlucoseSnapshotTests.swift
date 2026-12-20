import Foundation
import Testing
@testable import WidgetShared

/// The snapshot the app publishes and the merge of what a widget fetched (glucose 7.5, 8.3, 11.5).
struct GlucoseSnapshotTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "GlucoseSnapshotTests-\(UUID())/glucose")

    private func snapshot(_ points: [GlucosePoint], through: Date? = nil, version: Int = GlucoseSnapshot.currentVersion) -> GlucoseSnapshot {
        GlucoseSnapshot(
            points: points, holdWindowMinutes: 15, target: TargetRange(lower: 3.9, upper: 10.0), libreLinkUpSelected: true,
            cgmDeliveredThrough: through, version: version
        )
    }

    // MARK: Merge

    @Test func fetchedPointsAfterTheDeliveredThroughTimeAreAdded() {
        let stored = cgm(6.0, at: base, seq: 1)
        let fetched = [cgm(6.4, at: base + minutes(2)), cgm(6.2, at: base + minutes(1))]
        let merged = snapshot([stored], through: base).merged(with: fetched)
        #expect(merged == [stored, fetched[1], fetched[0]])
    }

    @Test func fetchedPointsAtOrBeforeTheDeliveredThroughTimeAreIgnored() {
        let stored = cgm(6.0, at: base, seq: 1)
        // A minute that holds nothing, and the delivered-through time itself: a reading the app
        // was delivered and no longer holds was deleted (7.5).
        let fetched = [cgm(5.0, at: base - minutes(10)), cgm(5.5, at: base + minutes(5))]
        #expect(snapshot([stored], through: base + minutes(5)).merged(with: fetched) == [stored])
    }

    @Test func withNothingDeliveredEveryFetchedPointOfAFreeMinuteIsAdded() {
        let fetched = [cgm(5.0, at: base - minutes(10)), cgm(5.5, at: base)]
        #expect(snapshot([]).merged(with: fetched) == fetched)
    }

    @Test func aMinuteThatHoldsACgmPointKeepsTheSnapshotsPoint() {
        let stored = cgm(6.0, at: base + minutes(1), seq: 1)
        let merged = snapshot([stored], through: base).merged(with: [cgm(9.0, at: base + minutes(1) + 20)])
        #expect(merged == [stored])
    }

    @Test func ofTwoFetchedPointsInOneMinuteTheEarlierIsKept() {
        let fetched = [cgm(7.0, at: base + 20), cgm(6.0, at: base + 5)]
        #expect(snapshot([]).merged(with: fetched) == [fetched[1]])
    }

    @Test func aBglPointDoesNotHoldAMinuteAgainstAFetchedPoint() {
        let meter = bgl(8.0, at: base, seq: 1)
        let fetched = cgm(6.0, at: base + 10)
        #expect(snapshot([meter]).merged(with: [fetched]) == [meter, fetched])
    }

    /// The case the `research` branch's merge tests begin with: a widget fetches a sensor reading
    /// knowing nothing of the meter reading holding the display. Here the merge only adds points,
    /// and the rules keep the held reading and take the trend from the fetched ones.
    @Test func aFetchedPointDuringAHoldLeavesTheHeldReadingCurrentAndGivesTheTrend() {
        let meter = bgl(9.4, at: base - minutes(3), seq: 2)
        let earlier = cgm(6.0, at: base - minutes(12), seq: 1)
        let fetched = cgm(8.4, at: base)
        let merged = snapshot([earlier, meter], through: base - minutes(12)).merged(with: [fetched])
        let current = GlucoseRules.currentGlucose(merged, holdWindow: minutes(15), at: base)
        #expect(current == CurrentGlucose(point: meter, trend: .risingFast))
        // Once the hold has ended the fetched reading is current.
        #expect(GlucoseRules.current(merged, holdWindow: minutes(15), at: base + minutes(13)) == fetched)
    }

    @Test func mergingNothingGivesTheSnapshotsPointsOldestFirst() {
        let points = [cgm(6.2, at: base + minutes(1), seq: 2), bgl(7.0, at: base - minutes(200), seq: 3), cgm(6.0, at: base, seq: 1)]
        #expect(snapshot(points).merged(with: []) == [points[1], points[2], points[0]])
    }

    // MARK: File

    @Test func aSnapshotIsReadBackAsWritten() throws {
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let written = snapshot([cgm(6.2, at: base + 0.123, seq: 7), bgl(7.0, at: base - 9, seq: nil)], through: base + 0.123)
        #expect(GlucoseSnapshot.read(from: directory) == nil)
        try written.write(to: directory)
        #expect(GlucoseSnapshot.read(from: directory) == written)
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "snapshot.json").path))
    }

    @Test func aSnapshotOfAnotherVersionReadsAsNoReading() throws {
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try snapshot([cgm(6.2, at: base)], version: GlucoseSnapshot.currentVersion + 1).write(to: directory)
        #expect(GlucoseSnapshot.read(from: directory) == nil)
    }

    @Test func aFileThatIsNotASnapshotReadsAsNoReading() throws {
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: SharedContainer.snapshot(in: directory))
        #expect(GlucoseSnapshot.read(from: directory) == nil)
    }

    /// An atomic replace writes a new file and renames it over the old one: the file is a new
    /// one, nothing else is left in the directory, and a write that cannot finish leaves the old.
    @Test func aWriteIsAnAtomicReplace() throws {
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
        }
        let file = SharedContainer.snapshot(in: directory)
        func fileNumber() throws -> UInt64 {
            try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? UInt64)
        }
        let first = snapshot([cgm(6.2, at: base)])
        try first.write(to: directory)
        let before = try fileNumber()
        try snapshot([cgm(6.4, at: base + minutes(1))]).write(to: directory)
        #expect(try fileNumber() != before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["snapshot.json"])

        let second = try #require(GlucoseSnapshot.read(from: directory))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        #expect(throws: (any Error).self) { try first.write(to: directory) }
        #expect(GlucoseSnapshot.read(from: directory) == second)
    }

    @Test func theSharedFilesAreInTheGlucoseDirectory() {
        #expect(SharedContainer.group == "group.rtob.MeData")
        #expect(SharedContainer.snapshot(in: directory).lastPathComponent == "snapshot.json")
        #expect(SharedContainer.widgetFetched(in: directory).lastPathComponent == "widget-fetched.json")
        #expect(SharedContainer.gate(in: directory).lastPathComponent == "gate.json")
        #expect(SharedContainer.gateLock(in: directory).lastPathComponent == "gate.lock")
    }
}
