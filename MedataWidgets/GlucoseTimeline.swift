import Foundation
import LibreLinkUp
import Platform
import WidgetKit
import WidgetShared

/// What one widget entry draws: the current glucose at its date and, for the chart layout, the
/// `cgm` points of the 3 hours before it.
nonisolated struct GlucoseEntry: TimelineEntry, Equatable {
    let date: Date
    let display: GlucoseDisplay
    let chart: [GlucosePoint]
}

/// Builds the widgets' entries (glucose design, Widgets). It reads the snapshot the app wrote and
/// never the database. While LibreLinkUp is the selected `cgm` connection it also fetches, under
/// the gate it shares with the app, keeps what it fetched for the app to store, and shows it by
/// the same rule the app will store it by (11.5). A fetch that fails or is refused changes nothing.
nonisolated struct GlucoseTimelineBuilder: Sendable {
    /// When the system should ask for the next timeline.
    enum Reload: Equatable, Sendable {
        case atEnd
        case after(Date)
    }

    /// `SharedContainer.glucose`; nil when the App Group container cannot be reached.
    let container: URL?
    var client = LibreLinkUpClient()
    var credentials: any CredentialStore = Credentials()
    var now: @Sendable () -> Date = { .now }
    var log = Log(category: "glucose")

    /// The entry for now from what is already on disk. Makes no request.
    func current(chart: Bool) -> GlucoseEntry {
        entries(stored(), chart: chart)[0]
    }

    func timeline(chart: Bool) async -> (entries: [GlucoseEntry], reload: Reload) {
        let (entries, reload) = await build(chart: chart)
        log.info(GlucoseLog.widgetTimeline(entries: entries.count, chart: chart))
        return (entries, reload)
    }

    private func build(chart: Bool) async -> (entries: [GlucoseEntry], reload: Reload) {
        guard let container, let snapshot = GlucoseSnapshot.read(from: container), snapshot.libreLinkUpSelected else {
            return (entries(stored(), chart: chart), .atEnd)
        }
        let gate = RequestGate(directory: container)
        // The widget reads the session and nothing else; on a 401 the fetcher records the forced
        // sign-in in the gate and the app signs in again.
        let fetcher = LibreLinkUpFetcher(client: client, gate: gate, credentials: credentials, log: log, now: now)
        if let points = try? await fetcher.fetch(.widget) {
            try? WidgetFetchedStore(directory: container).write(points, after: snapshot.cgmDeliveredThrough)
        }
        let instant = now()
        let opening = gate.nextOpening(now: instant)
        // An open gate means no slot was spent, as with no session: ask again an interval on, not at once.
        return (entries(stored(), chart: chart), .after(opening > instant ? opening : instant + RequestGate.interval))
    }

    /// The snapshot, with what the widgets fetched while LibreLinkUp is selected; nil with no snapshot.
    private func stored() -> (points: [GlucosePoint], settings: TimelinePlan.Settings)? {
        guard let container, let snapshot = GlucoseSnapshot.read(from: container) else { return nil }
        let fetched = snapshot.libreLinkUpSelected ? WidgetFetchedStore(directory: container).read() : []
        return (snapshot.merged(with: fetched), TimelinePlan.Settings(holdWindowMinutes: snapshot.holdWindowMinutes, target: snapshot.target))
    }

    private func entries(_ stored: (points: [GlucosePoint], settings: TimelinePlan.Settings)?, chart: Bool) -> [GlucoseEntry] {
        guard let stored else {
            // No snapshot: `—`. The range is not used when there is no reading.
            return [GlucoseEntry(date: now(), display: GlucoseDisplay(nil, target: TargetRange(lower: 3.9, upper: 10.0)), chart: [])]
        }
        return TimelinePlan.entries(points: stored.points, settings: stored.settings, now: now(), chart: chart)
            .map { GlucoseEntry(date: $0.date, display: $0.display, chart: $0.chart) }
    }
}

/// The one provider of both glucose widgets.
nonisolated struct GlucoseTimelineProvider: TimelineProvider {
    /// Whether the entries carry the chart's line.
    let chart: Bool
    var builder = GlucoseTimelineBuilder(container: SharedContainer.glucose)

    func placeholder(in context: Context) -> GlucoseEntry {
        builder.current(chart: chart)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (GlucoseEntry) -> Void) {
        completion(builder.current(chart: chart))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<GlucoseEntry>) -> Void) {
        Task {
            let timeline = await builder.timeline(chart: chart)
            let policy: TimelineReloadPolicy = switch timeline.reload {
            case .atEnd: .atEnd
            case .after(let date): .after(date)
            }
            completion(Timeline(entries: timeline.entries, policy: policy))
        }
    }
}
