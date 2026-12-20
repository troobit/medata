import Foundation

/// What the app publishes for the widgets, which never open the database (glucose design,
/// Snapshot and widget-fetched file). Written by the app alone, as `snapshot.json`.
public struct GlucoseSnapshot: Codable, Sendable, Equatable {
    /// A file of another version reads as no reading.
    public static let currentVersion = 1

    public let version: Int
    /// The last 3 hours, and the latest `cgm` and the latest `bgl` reading of any age, oldest first.
    public let points: [GlucosePoint]
    public let holdWindowMinutes: Int
    public let target: TargetRange
    public let libreLinkUpSelected: Bool
    /// The latest time LibreLinkUp or the sensor has delivered (glucose 7.1).
    public let cgmDeliveredThrough: Date?

    public init(points: [GlucosePoint], holdWindowMinutes: Int, target: TargetRange, libreLinkUpSelected: Bool, cgmDeliveredThrough: Date?) {
        self.init(
            version: Self.currentVersion, points: points, holdWindowMinutes: holdWindowMinutes, target: target,
            libreLinkUpSelected: libreLinkUpSelected, cgmDeliveredThrough: cgmDeliveredThrough
        )
    }

    init(version: Int, points: [GlucosePoint], holdWindowMinutes: Int, target: TargetRange, libreLinkUpSelected: Bool, cgmDeliveredThrough: Date?) {
        self.version = version
        self.points = points
        self.holdWindowMinutes = holdWindowMinutes
        self.target = target
        self.libreLinkUpSelected = libreLinkUpSelected
        self.cgmDeliveredThrough = cgmDeliveredThrough
    }

    /// The snapshot's points with the points a widget fetched, oldest first, by the ingestor's rule
    /// for a LibreLinkUp delivery: a fetched point is added only when it is timed after
    /// `cgmDeliveredThrough` and its minute holds no `cgm` point, counting points added before it.
    /// So what a widget shows from a fetch is what the app will store (glucose 8.3, 11.5), and a
    /// reading the user deleted does not come back from the widget's file (7.5).
    public func merged(with fetched: [GlucosePoint]) -> [GlucosePoint] {
        let through = cgmDeliveredThrough.map(GlucoseRules.milliseconds)
        var minutes = Set(points.filter { $0.provenance == .cgm }.map { GlucoseRules.minute(of: $0.time) })
        var merged = points
        for point in fetched.sorted(by: { $0.time < $1.time }) {
            if let through, GlucoseRules.milliseconds(point.time) <= through { continue }
            if point.provenance == .cgm, !minutes.insert(GlucoseRules.minute(of: point.time)).inserted { continue }
            merged.append(point)
        }
        return merged.sorted { $0.time < $1.time }
    }

    // MARK: The file

    /// The snapshot in `directory`, or nil when there is none, it cannot be read, or it is of
    /// another version: the widget then shows no reading.
    public static func read(from directory: URL) -> GlucoseSnapshot? {
        guard let data = try? Data(contentsOf: directory.appending(path: SharedContainer.snapshot)),
              let snapshot = try? JSONDecoder().decode(GlucoseSnapshot.self, from: data),
              snapshot.version == currentVersion
        else { return nil }
        return snapshot
    }

    /// Replaces `snapshot.json` in `directory` whole, creating the directory when absent. A reader
    /// sees the old file or the new one, never part of either.
    public func write(to directory: URL) throws {
        try SharedContainer.write(try JSONEncoder().encode(self), to: directory.appending(path: SharedContainer.snapshot))
    }
}

/// The files glucose shares between the app and the widgets, in the `glucose/` directory of the
/// App Group container (glucose design, Snapshot and widget-fetched file).
public enum SharedContainer {
    public static let appGroup = "group.rtob.MeData"

    /// `glucose/` in the App Group container; nil only where the App Group is not provisioned.
    public static var glucose: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appending(path: "glucose", directoryHint: .isDirectory)
    }

    /// Written by the app; read by the widgets.
    public static let snapshot = "snapshot.json"
    /// Written by the widgets; read by the widgets and the app.
    public static let widgetFetched = "widget-fetched.json"
    /// The request gate's state and its lock, used by both.
    public static let gate = "gate.json"
    public static let gateLock = "gate.lock"

    /// Writes `data` to `file` by an atomic replace, readable after the first unlock following a
    /// restart, so a widget built on a locked phone can read it.
    public static func write(_ data: Data, to file: URL) throws {
        let directory = file.deletingLastPathComponent()
        #if os(iOS)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        #endif
    }
}
