import Foundation
import Testing
@testable import WidgetShared

/// `GlucoseSnapshot`: the merge of what a widget fetched (glucose 11.5, 7.5) and the file the app
/// writes (11.2). The merge cases follow `GlucoseSnapshotMergeTests` on the `research` branch, each
/// restated for points merged under the ingestor's rule and read through `GlucoseRules`.
struct GlucoseSnapshotTests {
    typealias Rules = GlucoseRulesTests

    static let range = TargetRange(lower: 3.9, upper: 10.0)
    static let hold: TimeInterval = 15 * 60

    static func snapshot(_ points: [GlucosePoint], through: Date?) -> GlucoseSnapshot {
        GlucoseSnapshot(points: points, holdWindowMinutes: 15, target: range, libreLinkUpSelected: true, cgmDeliveredThrough: through)
    }

    static func current(_ points: [GlucosePoint], at minutes: Double = 0) -> CurrentGlucose? {
        GlucoseRules.currentGlucose(points, holdWindow: hold, at: Rules.at(minutes))
    }

    // MARK: A held reading (research cases 1 and 3)

    @Test func aFetchedCgmDuringAHoldKeepsTheHeldReadingAndTakesPartInTheTrend() {
        let held = Rules.bgl(-3, 9.4)
        let snapshot = Self.snapshot([Rules.cgm(-20, 5.0), Rules.cgm(-10, 6.0), held], through: Rules.at(-10))
        let merged = snapshot.merged(with: [Rules.cgm(0, 9.0)])
        #expect(merged.contains(Rules.cgm(0, 9.0)))
        // The value stays held; the arrow follows the fetched reading.
        #expect(Self.current(snapshot.points)?.trend == .risingSlowly)
        #expect(Self.current(merged) == CurrentGlucose(point: held, trend: .risingFast))
    }

    @Test func anExpiredHoldNoLongerKeepsTheBglReading() {
        let snapshot = Self.snapshot([Rules.bgl(-30, 9.4), Rules.cgm(-31, 6.0)], through: Rules.at(-31))
        let merged = snapshot.merged(with: [Rules.cgm(0, 6.1)])
        #expect(Self.current(merged)?.point == Rules.cgm(0, 6.1))
    }

    @Test func aFetchedCgmAtTheInstantOfAHeldBglDoesNotDisplaceIt() {
        let held = Rules.bgl(-5, 9.1)
        let snapshot = Self.snapshot([held], through: Rules.at(-10))
        let merged = snapshot.merged(with: [Rules.cgm(-5, 6.4)])
        #expect(merged.count == 2)
        #expect(Self.current(merged)?.point == held)
    }

    // MARK: A minute already held (research case 2)

    @Test func aMinuteThatHoldsACgmPointKeepsTheSnapshotsPoint() {
        let stored = Rules.cgm(-5, 6.4)
        let snapshot = Self.snapshot([stored], through: Rules.at(-6))
        // 20 seconds after it is the same minute.
        let merged = snapshot.merged(with: [GlucosePoint(time: Rules.at(-5, seconds: 20), mmol: 7.9, provenance: .cgm, seq: nil)])
        #expect(merged == [stored])
    }

    @Test func twoFetchedPointsForOneMinuteKeepTheEarlier() {
        let snapshot = Self.snapshot([], through: Rules.at(-10))
        let earlier = GlucosePoint(time: Rules.at(0, seconds: -20), mmol: 6.0, provenance: .cgm, seq: nil)
        let later = GlucosePoint(time: Rules.at(0, seconds: 25), mmol: 7.0, provenance: .cgm, seq: nil)
        #expect(snapshot.merged(with: [later, earlier]) == [earlier])
    }

    // MARK: Newer and older (research case 3)

    @Test func aFetchedPointAfterTheDeliveredThroughTimeIsAddedAndShown() {
        let snapshot = Self.snapshot([Rules.cgm(-5, 6.4)], through: Rules.at(-5))
        let merged = snapshot.merged(with: [Rules.cgm(0, 7.1)])
        #expect(merged == [Rules.cgm(-5, 6.4), Rules.cgm(0, 7.1)])
        #expect(Self.current(merged)?.point == Rules.cgm(0, 7.1))
    }

    @Test(arguments: [-60.0, -5.0, 0.0])
    func aFetchedPointAtOrBeforeTheDeliveredThroughTimeIsIgnored(minutes: Double) {
        let snapshot = Self.snapshot([Rules.cgm(0, 6.4)], through: Rules.at(0))
        #expect(snapshot.merged(with: [Rules.cgm(minutes - 1, 9.1)]) == [Rules.cgm(0, 6.4)])
        // Exactly at the time is at or before it.
        #expect(snapshot.merged(with: [GlucosePoint(time: Rules.at(0), mmol: 9.1, provenance: .cgm, seq: nil)]) == [Rules.cgm(0, 6.4)])
    }

    @Test func everyFetchedPointIsAddedToASnapshotThatHasNone() {
        let snapshot = Self.snapshot([], through: nil)
        let fetched = [Rules.cgm(-60, 6.4), Rules.cgm(-30, 6.5)]
        #expect(snapshot.merged(with: fetched) == fetched)
    }

    @Test(arguments: 0..<100)
    func mergingNeverRemovesAPointOfTheSnapshot(seed: Int) {
        var random = SplitMix64(seed: UInt64(seed))
        let points = Rules.randomPoints(using: &random).sorted { $0.time < $1.time }
        let through = Bool.random(using: &random) ? Rules.at(Double(Int.random(in: 0...120, using: &random))) : nil
        let fetched = Rules.randomPoints(using: &random).map { GlucosePoint(time: $0.time, mmol: $0.mmol, provenance: .cgm, seq: nil) }
        let merged = Self.snapshot(points, through: through).merged(with: fetched)
        #expect(points.allSatisfy(merged.contains), "seed \(seed)")
        #expect(merged == merged.sorted { $0.time < $1.time }, "seed \(seed)")
    }

    // MARK: Deletion (research: deletion-authorised rollback)

    @Test func aReadingDeletedInTheAppDoesNotReturnFromTheWidgetsFile() {
        // The app stored the reading at 0, the user deleted it, and the app wrote a new snapshot.
        // The widget's file still holds it.
        let snapshot = Self.snapshot([Rules.cgm(-10, 6.1)], through: Rules.at(0))
        let merged = snapshot.merged(with: [Rules.cgm(0, 9.4)])
        #expect(merged == [Rules.cgm(-10, 6.1)])
        #expect(Self.current(merged)?.point == Rules.cgm(-10, 6.1))
    }

    @Test func aDeletionOfAnotherReadingLeavesANewerFetchedReadingShown() {
        let snapshot = Self.snapshot([Rules.cgm(-10, 6.1)], through: Rules.at(-10))
        let merged = snapshot.merged(with: [Rules.cgm(-20, 9.4), Rules.cgm(0, 9.4)])
        #expect(merged == [Rules.cgm(-10, 6.1), Rules.cgm(0, 9.4)])
    }

    @Test func withEveryReadingDeletedAndNothingNewerThereIsNoReading() {
        let snapshot = Self.snapshot([], through: Rules.at(0))
        #expect(Self.current(snapshot.merged(with: [Rules.cgm(-1, 9.4), Rules.cgm(0, 9.5)])) == nil)
    }

    // MARK: The file

    let directory = FileManager.default.temporaryDirectory.appending(path: "GlucoseSnapshotTests-\(UUID())/glucose")

    @Test func aWrittenSnapshotReadsBack() throws {
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let snapshot = Self.snapshot([Rules.cgm(-5, 6.4), Rules.bgl(-3, 9.1)], through: Rules.at(-5))
        try snapshot.write(to: directory)
        #expect(GlucoseSnapshot.read(from: directory) == snapshot)
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: SharedContainer.snapshot).path))
    }

    @Test func noFileOrAnUnreadableOneIsNoReading() throws {
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        #expect(GlucoseSnapshot.read(from: directory) == nil)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: directory.appending(path: SharedContainer.snapshot))
        #expect(GlucoseSnapshot.read(from: directory) == nil)
    }

    @Test func aSnapshotOfAnotherVersionIsNoReading() throws {
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let other = GlucoseSnapshot(
            version: GlucoseSnapshot.currentVersion + 1, points: [Rules.cgm(0, 6.4)], holdWindowMinutes: 15, target: Self.range,
            libreLinkUpSelected: false, cgmDeliveredThrough: nil
        )
        try other.write(to: directory)
        #expect(GlucoseSnapshot.read(from: directory) == nil)
    }

    @Test func aWriteReplacesTheFileWhole() throws {
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let file = directory.appending(path: SharedContainer.snapshot)
        try Self.snapshot([Rules.cgm(-5, 6.4)], through: nil).write(to: directory)
        let first = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int
        let second = Self.snapshot([Rules.cgm(0, 7.0)], through: Rules.at(0))
        try second.write(to: directory)
        let replaced = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int
        // A new file renamed over the old one, never the old one rewritten in place.
        #expect(first != nil && replaced != nil && first != replaced)
        #expect(GlucoseSnapshot.read(from: directory) == second)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == [SharedContainer.snapshot])
    }

    @Test func theSharedFilesAreInTheGlucoseDirectoryOfTheAppGroup() {
        #expect(SharedContainer.appGroup == "group.rtob.MeData")
        #expect(SharedContainer.glucose.map(\.lastPathComponent) ?? "glucose" == "glucose")
        #expect([SharedContainer.snapshot, SharedContainer.widgetFetched, SharedContainer.gate, SharedContainer.gateLock]
            == ["snapshot.json", "widget-fetched.json", "gate.json", "gate.lock"])
    }
}
