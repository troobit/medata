import Foundation

/// The App Group container the app and the widgets share (glucose design, Snapshot and
/// widget-fetched file). Each file in it has one writer.
public enum SharedContainer {
    public static let group = "group.rtob.MeData"

    /// The `glucose/` directory of the App Group container; nil when the container cannot be reached.
    public static var glucose: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appending(path: "glucose", directoryHint: .isDirectory)
    }

    /// Written by the app, read by the widgets.
    public static func snapshot(in directory: URL) -> URL { directory.appending(path: "snapshot.json") }
    /// Written by the widgets, read by the widgets and drained by the app.
    public static func widgetFetched(in directory: URL) -> URL { directory.appending(path: "widget-fetched.json") }
    /// The request gate's state, read and written under `gateLock`.
    public static func gate(in directory: URL) -> URL { directory.appending(path: "gate.json") }
    public static func gateLock(in directory: URL) -> URL { directory.appending(path: "gate.lock") }

    /// Replaces `file` in one step, so a reader sees the old file or the new one, making its
    /// directory if there is none. On iOS the file is readable after the first unlock following a restart.
    public static func write(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try data.write(to: file, options: options)
    }
}

/// What the app publishes for the widgets, which never open the database: the recent readings and
/// the settings the rules need (glucose design, Snapshot).
public struct GlucoseSnapshot: Codable, Sendable, Equatable {
    /// The version this build writes and reads. A snapshot of any other reads as no reading.
    public static let currentVersion = 1

    public let version: Int
    /// The last 3 hours, plus the latest `cgm` and the latest `bgl` reading of any age.
    public let points: [GlucosePoint]
    public let holdWindowMinutes: Int
    public let target: TargetRange
    public let libreLinkUpSelected: Bool
    /// The latest reading time LibreLinkUp or the sensor has delivered to the app (7.1).
    public let cgmDeliveredThrough: Date?

    public init(
        points: [GlucosePoint], holdWindowMinutes: Int, target: TargetRange, libreLinkUpSelected: Bool,
        cgmDeliveredThrough: Date?, version: Int = GlucoseSnapshot.currentVersion
    ) {
        self.version = version
        self.points = points
        self.holdWindowMinutes = holdWindowMinutes
        self.target = target
        self.libreLinkUpSelected = libreLinkUpSelected
        self.cgmDeliveredThrough = cgmDeliveredThrough
    }

    /// The snapshot's points with the points a widget fetched, oldest first. A fetched point is
    /// added only when its time is after `cgmDeliveredThrough` and its minute holds no `cgm` point
    /// already. This is the ingestor's rule on the same inputs, so what a widget shows from a
    /// fetch is what the app will store (8.3, 11.5), and a reading the app has been delivered and
    /// the user then deleted does not come back from the file (7.5).
    public func merged(with fetched: [GlucosePoint]) -> [GlucosePoint] {
        let through = cgmDeliveredThrough.map(GlucoseRules.milliseconds(of:))
        var minutes = Set(points.filter { $0.provenance == .cgm }.map { GlucoseRules.minute(of: $0.time) })
        var merged = points
        // Oldest first, as the ingestor takes them; points of one time in the order fetched.
        for (_, point) in fetched.enumerated().sorted(by: { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }) {
            if let through, GlucoseRules.milliseconds(of: point.time) <= through { continue }
            guard point.provenance == .cgm, minutes.insert(GlucoseRules.minute(of: point.time)).inserted else { continue }
            merged.append(point)
        }
        return merged.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
    }

    // MARK: File

    /// The snapshot in `directory`; nil when there is none, it cannot be read, or it was written
    /// by a build with another version.
    public static func read(from directory: URL) -> GlucoseSnapshot? {
        guard let data = try? Data(contentsOf: SharedContainer.snapshot(in: directory)),
              let snapshot = try? JSONDecoder().decode(GlucoseSnapshot.self, from: data),
              snapshot.version == currentVersion else { return nil }
        return snapshot
    }

    /// Replaces the snapshot in `directory` in one step.
    public func write(to directory: URL) throws {
        try SharedContainer.write(try JSONEncoder().encode(self), to: SharedContainer.snapshot(in: directory))
    }
}
