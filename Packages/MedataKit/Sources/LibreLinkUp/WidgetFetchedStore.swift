import Foundation
import WidgetShared

/// `widget-fetched.json`: the points a widget fetched from LibreLinkUp itself, which the widgets
/// show at once and the app stores at its next run (glucose 11.5). Widgets write it; the app reads
/// it, and removes it only on disconnecting. The app does not clear it after storing its points:
/// the widget's next write leaves out every point at or before the delivered-through time.
public struct WidgetFetchedStore: Sendable {
    private let file: URL

    /// `directory` is `SharedContainer.glucose`.
    public init(directory: URL) {
        file = directory.appending(path: SharedContainer.widgetFetched)
    }

    /// The points held, oldest first; none when there is no file or it cannot be read.
    public func read() -> [GlucosePoint] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([GlucosePoint].self, from: data)) ?? []
    }

    /// Adds `fetched` to the points held and replaces the file whole. Only points timed after
    /// `deliveredThrough`, the snapshot's `cgmDeliveredThrough`, are kept, those already held
    /// included, and a minute already held keeps its point: the ingestor's rule, so the file holds
    /// only what the app has not yet stored (glucose 7.1, 2.2).
    public func write(_ fetched: [GlucosePoint], deliveredThrough: Date?) throws {
        let through = deliveredThrough.map(GlucoseRules.milliseconds)
        var minutes = Set<Int64>()
        var kept: [GlucosePoint] = []
        for point in read() + fetched.sorted(by: { $0.time < $1.time }) {
            if let through, GlucoseRules.milliseconds(point.time) <= through { continue }
            guard minutes.insert(GlucoseRules.minute(of: point.time)).inserted else { continue }
            kept.append(point)
        }
        try SharedContainer.write(try JSONEncoder().encode(kept.sorted { $0.time < $1.time }), to: file)
    }

    /// Deletes the file, on disconnecting LibreLinkUp (3.4). No file is not an error.
    public func remove() throws {
        do {
            try FileManager.default.removeItem(at: file)
        } catch CocoaError.fileNoSuchFile {
            return
        }
    }
}
