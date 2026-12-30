import Foundation
import Observation
import Platform
import WidgetShared

/// The three sources and the `cgm` connection choice (glucose design, Sources). Of LibreLinkUp and
/// the sensor only the selected one reads; Apple Health reads whenever it is connected (3.1). The
/// selection is changed by `select` alone, which only the user calls: nothing a source does or
/// fails at changes it (5.8).
@MainActor
@Observable
public final class GlucoseSources {
    /// Each source's status, following the source (12.3). Until a source has answered, it is the
    /// status the run before left, so the last reading time shows at once.
    public private(set) var status: [SourceID: SourceStatus]
    public let appleHealth: AppleHealthSource
    public let libreLinkUp: LibreLinkUpSource
    public let sensor: SensorSource

    private let ingestor: GlucoseIngestor
    /// Holds the glucose settings, the selection among them, and publishes it to the widgets.
    private let service: GlucoseService
    private let log = Log(category: "glucose")
    @ObservationIgnored private var following: [Task<Void, Never>] = []
    /// The launch's `start()`, which the background refresh task waits for.
    @ObservationIgnored private var launching: Task<Void, Never>?

    /// Starts nothing: `start` does, at launch.
    public init(
        appleHealth: AppleHealthSource, libreLinkUp: LibreLinkUpSource, sensor: SensorSource, ingestor: GlucoseIngestor,
        service: GlucoseService, defaults: UserDefaults
    ) {
        self.appleHealth = appleHealth
        self.libreLinkUp = libreLinkUp
        self.sensor = sensor
        self.ingestor = ingestor
        self.service = service
        let sources: [any GlucoseSource] = [appleHealth, libreLinkUp, sensor]
        status = Dictionary(uniqueKeysWithValues: sources.map {
            ($0.id, SourceStatusStore($0.id, defaults: defaults).status ?? SourceStatus(state: .notConnected))
        })
        // One task a source, so none waits on another (3.5).
        following = sources.map { source in
            Task { [weak self] in
                self?.status[source.id] = await source.status
                for await status in source.statuses {
                    self?.status[source.id] = status
                }
            }
        }
    }

    isolated deinit {
        following.forEach { $0.cancel() }
    }

    /// Which of the sensor and LibreLinkUp reads.
    public var cgmConnection: CgmConnection {
        service.settings.cgmConnection
    }

    /// Begins reading, at launch: Apple Health when it is connected, and the selected one of
    /// LibreLinkUp and the sensor when it is set up (3.1). The two run side by side, so a request
    /// that has not answered holds nothing else up (3.5).
    public func start() async {
        async let health: Void = appleHealth.start()
        async let cgm: Void = selected.start()
        _ = await (health, cgm)
    }

    /// `start()` in a task, at launch. The background refresh task waits for it.
    public func launch() {
        launching = Task { await start() }
    }

    /// What the background refresh task runs (5.3). It waits for the launch's start first, so the
    /// task does not end while what the launch began is still reading; LibreLinkUp's cycle then
    /// waits for any fetch in flight.
    public func refreshInBackground() async {
        await launching?.value
        guard !Task.isCancelled else { return }
        await libreLinkUp.backgroundRefresh()
    }

    /// The app was opened: Apple Health reads from its anchor; LibreLinkUp stores what the widgets
    /// fetched and fetches if the gate is open; the sensor connects if no connection is being
    /// followed. Each only while it is set up, and the last two only while selected (glucose
    /// design, Schedules).
    public func sceneBecameActive() async {
        await start()
    }

    /// The user's change of the `cgm` connection (5.8): the one that loses the selection stops and
    /// keeps its credentials or pairing, the first delivery that follows is exempt from the
    /// rule of deleted readings (7.2), and the other starts if it is set up.
    public func select(_ connection: CgmConnection) async {
        guard connection != cgmConnection else { return }
        let losing = selected
        // Stored first: each source reads the selection from the stored settings.
        service.settings.cgmConnection = connection
        await losing.stop()
        // A choice made while this one waited has done the rest itself.
        guard connection == cgmConnection else { return }
        do {
            try ingestor.exemptNextDelivery()
        } catch {
            let error = error as NSError
            log.error("exemption_not_set", .code("\(error.domain).\(error.code)"))
        }
        await selected.start()
    }

    // MARK: Apple Health writers (4.5)

    /// Every app or device whose Apple Health samples have been read, by name; none when they
    /// cannot be read.
    public func healthWriters() -> [HealthWriter] {
        do {
            return try ingestor.healthWriters()
        } catch {
            let error = error as NSError
            log.error("writers_not_read", .code("\(error.domain).\(error.code)"))
            return []
        }
    }

    /// What a writer's samples are stored as from now on; stored readings stay as they are.
    public func setProvenance(_ provenance: Provenance, ofHealthWriter bundleID: String) {
        do {
            try ingestor.setProvenance(provenance, ofHealthWriter: bundleID)
        } catch {
            let error = error as NSError
            log.error("writer_not_set", .code("\(error.domain).\(error.code)"))
        }
    }

    private var selected: any GlucoseSource {
        switch cgmConnection {
        case .sensor: sensor
        case .libreLinkUp: libreLinkUp
        }
    }
}
