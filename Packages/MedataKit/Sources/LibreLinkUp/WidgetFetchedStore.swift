import Foundation
import WidgetShared

/// `widget-fetched.json`: the points a widget fetched from LibreLinkUp itself, kept until the app
/// has stored them (glucose design, Snapshot and widget-fetched file). Widgets write it; the app
/// reads it and removes it only when LibreLinkUp is disconnected.
public struct WidgetFetchedStore: Sendable {
    private let file: URL

    /// `directory` is `SharedContainer.glucose`.
    public init(directory: URL) {
        file = SharedContainer.widgetFetched(in: directory)
    }

    /// The points in the file, oldest first; none when there is no file or it cannot be read.
    public func read() -> [GlucosePoint] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([GlucosePoint].self, from: data)) ?? []
    }

    /// How far back from the latest point the file goes: as far as the service's own history.
    private static let reach: TimeInterval = 12 * 3600

    /// Replaces the file with the points already in it and `points`, leaving out every point timed
    /// at or before `cgmDeletedThrough`, the snapshot's, and those over 12 hours older than the
    /// latest. Of two points at one time the newly fetched one is kept.
    public func write(_ points: [GlucosePoint], after cgmDeletedThrough: Date?) throws {
        let through = cgmDeletedThrough.map(GlucoseRules.milliseconds(of:))
        var kept: [Int64: GlucosePoint] = [:]
        for point in read() + points {
            let time = GlucoseRules.milliseconds(of: point.time)
            if let through, time <= through { continue }
            kept[time] = point
        }
        let all = kept.sorted { $0.key < $1.key }.map(\.value)
        let ordered = all.filter { point in all.last.map { point.time >= $0.time - Self.reach } ?? true }
        try SharedContainer.write(try JSONEncoder().encode(ordered), to: file)
    }

    public func remove() {
        try? FileManager.default.removeItem(at: file)
    }
}
