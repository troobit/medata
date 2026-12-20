import Foundation
import Observation
import Platform
import WidgetShared

/// The three sources and the user's choice of `cgm` connection (glucose design, Sources). Apple
/// Health reads whenever it is connected; of LibreLinkUp and the sensor only the selected one
/// reads, and only the user changes which (3.1, 5.8). Each source is started in its own task, so
/// one that waits or fails delays no other (3.5).
@MainActor @Observable public final class GlucoseSources {
    /// Each source's latest status, for Glucose settings (3.2, 12.3).
    public private(set) var status: [SourceID: SourceStatus] = [:]
    /// What the sensor's state is derived from, read again with each status it sends. Glucose
    /// settings derives the state from it as time passes, so `Connected` becomes `No signal` with
    /// no event (6.6, 12.3).
    public private(set) var sensorConditions = SensorConditions()
    public let appleHealth: AppleHealthSource
    public let libreLinkUp: LibreLinkUpSource
    public let sensor: SensorSource

    /// Kept in the glucose settings, so the snapshot tells the widgets whether to fetch (11.5).
    public var cgmConnection: CgmConnection {
        service.settings.cgmConnection
    }

    /// The sources' start at launch.
    @ObservationIgnored private(set) var launching: Task<Void, Never>?
    private let ingestor: GlucoseIngestor
    private let service: GlucoseService
    private let log = Log(category: "glucose")

    /// Starts the sources at once, so they read on a background launch with no scene.
    public init(
        appleHealth: AppleHealthSource, libreLinkUp: LibreLinkUpSource, sensor: SensorSource, ingestor: GlucoseIngestor,
        service: GlucoseService
    ) {
        self.appleHealth = appleHealth
        self.libreLinkUp = libreLinkUp
        self.sensor = sensor
        self.ingestor = ingestor
        self.service = service
        for source in [appleHealth, libreLinkUp, sensor] as [any GlucoseSource] {
            follow(source)
        }
        launching = Task { await self.startSources(.launch) }
    }

    /// Makes `connection` the one of LibreLinkUp and the sensor that reads. Called only by the
    /// user, from Glucose settings; no failure of any source changes the selection (5.8). Stops
    /// the other, which keeps its credentials or pairing; exempts the next delivery (7.2); and
    /// starts the selected one, which reads if it is set up.
    public func select(_ connection: CgmConnection) async {
        guard connection != cgmConnection else { return }
        service.settings.cgmConnection = connection
        let other: any GlucoseSource = connection == .sensor ? libreLinkUp : sensor
        await other.stop()
        // A choice made while this one waited stands instead.
        guard connection == cgmConnection else { return }
        do {
            try ingestor.exemptNextDelivery()
        } catch {
            let error = error as NSError
            log.error("exempt_failed", .code("\(error.domain).\(error.code)"))
        }
        switch connection {
        case .libreLinkUp: await libreLinkUp.start(.select)
        case .sensor: await sensor.start()
        }
    }

    /// At every app open: Apple Health's anchored read, LibreLinkUp's drain and fetch if the gate
    /// is open, or the sensor's reconnect if not connected (glucose design, Schedules).
    public func sceneBecameActive() async {
        await startSources(.appOpen)
    }

    /// What the background refresh task runs (5.3): LibreLinkUp's drain and fetch while it is
    /// the `cgm` connection. Waits for the launch's start first, so the task does not end, and
    /// the app is not suspended, while the fetch the launch began is still running.
    public func refreshInBackground() async {
        await launching?.value
        guard cgmConnection == .libreLinkUp else { return }
        await libreLinkUp.start(.backgroundTask)
    }

    // MARK: Starting

    /// Starts Apple Health, which reads only while connected, and the selected one of LibreLinkUp
    /// and the sensor, each in its own task. Each `start` does what an app open asks of that source;
    /// `trigger` names the read and the fetch in the log.
    private func startSources(_ trigger: ReadTrigger) async {
        let appleHealth = appleHealth
        let libreLinkUp = libreLinkUp
        let sensor = sensor
        let connection = cgmConnection
        await withDiscardingTaskGroup { group in
            group.addTask { await appleHealth.start(trigger) }
            group.addTask {
                switch connection {
                case .libreLinkUp: await libreLinkUp.start(trigger)
                case .sensor: await sensor.start()
                }
            }
        }
    }

    private func follow(_ source: any GlucoseSource) {
        let id = source.id
        let statuses = source.statuses
        let sensor = sensor
        Task { [weak self] in
            // Every status sent, equal or not, is read: a change of conditions can leave the
            // state derived now as it was.
            for await status in statuses {
                self?.status[id] = status
                if id == .sensor {
                    let conditions = await sensor.conditions
                    self?.sensorConditions = conditions
                }
            }
        }
    }
}
