import Foundation
import LibreLinkUp
import Platform
import WidgetKit
import WidgetShared

// The glucose widgets' timeline (glucose design, Widgets). The widgets never open the database:
// they read the snapshot the app writes and, while LibreLinkUp is the `cgm` connection, fetch from
// it themselves through the request gate the app also uses (11.2, 11.5).

/// One entry: the current glucose at `date`, and for the chart the `cgm` points of the 3 hours
/// before it.
nonisolated struct GlucoseEntry: TimelineEntry, Equatable {
    let date: Date
    let display: GlucoseDisplay
    let chart: [GlucosePoint]

    /// `—` and nothing else: there is no snapshot, or it holds no reading (11.3).
    static func noReading(at date: Date) -> GlucoseEntry {
        // With no reading the range is never read.
        GlucoseEntry(date: date, display: GlucoseDisplay(nil, target: TargetRange(lower: 3.9, upper: 10.0)), chart: [])
    }
}

/// What a build gives: the entries, and when to ask for the next build.
nonisolated struct GlucoseTimeline: Equatable {
    enum Reload: Equatable {
        /// The gate's next opening, while LibreLinkUp is selected (11.5).
        case after(Date)
        /// After the last entry.
        case atEnd
    }

    let entries: [GlucoseEntry]
    let reload: Reload
}

/// Builds a timeline. `GlucoseTimelineProvider` only adapts it, so tests build with a temporary
/// container and a stub transport.
nonisolated struct GlucoseTimelineBuilder: Sendable {
    /// `SharedContainer.glucose`; nil where the App Group is not provisioned.
    let directory: URL?
    let client: LibreLinkUpClient
    /// Read for `libreLinkUpSession` alone, by the fetcher.
    let credentials: any CredentialStore
    let log: Log

    init(
        directory: URL? = SharedContainer.glucose, client: LibreLinkUpClient = LibreLinkUpClient(), credentials: any CredentialStore = Credentials(),
        log: Log = Log(category: "glucose")
    ) {
        self.directory = directory
        self.client = client
        self.credentials = credentials
        self.log = log
    }

    /// Reads the snapshot. While LibreLinkUp is selected, fetches if the gate grants a slot, adds
    /// what it fetched to `widget-fetched.json`, and merges the file's points, so readings fetched
    /// at an earlier build stay shown until the app has stored them. A refused or failed fetch adds
    /// nothing and shows nothing. `chart` gives the chart layout's entries and points. Logs how
    /// long the build took.
    func build(now: Date, chart: Bool) async -> GlucoseTimeline {
        let start = ContinuousClock.now
        defer { log.info("widget_timeline_built", .ms(since: start)) }
        guard let directory, let snapshot = GlucoseSnapshot.read(from: directory) else {
            return GlucoseTimeline(entries: [.noReading(at: now)], reload: .atEnd)
        }
        var points = snapshot.points
        var reload = GlucoseTimeline.Reload.atEnd
        if snapshot.libreLinkUpSelected {
            let gate = RequestGate(directory: directory)
            let fetched = WidgetFetchedStore(directory: directory)
            let fetcher = LibreLinkUpFetcher(client: client, gate: gate, credentials: credentials, log: log)
            if case .fetched(let new)? = try? await fetcher.fetch(now: now, trigger: .widget) {
                // Unwritten points are not shown: the app could not store them, and Home would differ.
                try? fetched.write(new, deliveredThrough: snapshot.cgmDeliveredThrough)
            }
            points = snapshot.merged(with: fetched.read())
            reload = .after(gate.nextOpening(now: now))
        }
        let settings = TimelinePlan.Settings(holdWindowMinutes: snapshot.holdWindowMinutes, target: snapshot.target)
        let entries = TimelinePlan.entries(points: points, settings: settings, now: now, chart: chart)
        return GlucoseTimeline(entries: entries.map { GlucoseEntry(date: $0.date, display: $0.display, chart: $0.chart) }, reload: reload)
    }
}

/// The provider both glucose widgets use.
nonisolated struct GlucoseTimelineProvider: TimelineProvider {
    /// The chart layout: an entry every 5 minutes for 3 hours, each with its points.
    let chart: Bool
    var builder = GlucoseTimelineBuilder()

    func placeholder(in context: Context) -> GlucoseEntry {
        .noReading(at: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (GlucoseEntry) -> Void) {
        let builder = builder
        let chart = chart
        Task {
            let timeline = await builder.build(now: .now, chart: chart)
            completion(timeline.entries.first ?? .noReading(at: .now))
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<GlucoseEntry>) -> Void) {
        let builder = builder
        let chart = chart
        Task {
            let timeline = await builder.build(now: .now, chart: chart)
            let policy: TimelineReloadPolicy = switch timeline.reload {
            case .after(let date): .after(date)
            case .atEnd: .atEnd
            }
            completion(Timeline(entries: timeline.entries, policy: policy))
        }
    }
}
