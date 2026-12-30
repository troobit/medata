import Foundation
import LibreLinkUp
import Platform
import WidgetShared

/// The FreeStyle Libre 3+ read directly: pairing, the connection, and turning what the decoder
/// reads into deliveries (glucose design, Sensor). It needs no network and nothing of the
/// vendor's (6.2, 6.10).
public actor SensorSource: GlucoseSource {
    static let peripheralKey = "glucose.sensor.peripheral"
    static let endedKey = "glucose.source.sensor.ended"

    public nonisolated let id = SourceID.sensor
    public nonisolated let statuses: AsyncStream<SourceStatus>

    private let published: AsyncStream<SourceStatus>.Continuation
    private let ingestor: GlucoseIngestor
    private let link: any SensorLink
    private let decoder: any SensorDecoder
    private let credentials: any CredentialStore
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let store: SourceStatusStore
    private let now: @Sendable () -> Date
    private let log: Log

    /// Follows the link for the paired sensor, connecting again after every disconnection (6.4).
    private var connection: Task<Void, Never>?
    /// The decoder's session on the open connection.
    private var session: Task<Void, Never>?
    /// The pairing search that is running, if one is.
    private var search: UUID?
    private var bluetooth: BluetoothState?
    private var sessionFailure: SensorReadFailure?
    private var connectedSinceLaunch = false
    /// The time of the last reading read from the paired sensor; the next session asks from here (6.5).
    private var lastReadingAt: Date?

    /// `now` is the clock the published state is worked out at.
    public init(
        ingestor: GlucoseIngestor, link: any SensorLink, decoder: any SensorDecoder, credentials: any CredentialStore,
        defaults: UserDefaults, log: Log = Log(category: "glucose"), now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.ingestor = ingestor
        self.log = log
        self.link = link
        self.decoder = decoder
        self.credentials = credentials
        self.defaults = defaults
        self.now = now
        store = SourceStatusStore(.sensor, defaults: defaults)
        lastReadingAt = store.status?.lastReadingAt
        // Only the latest status matters to whoever follows.
        (statuses, published) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Whether a sensor is paired, for the app to ask before the source is made (6.4).
    public static func isPaired(in defaults: UserDefaults) -> Bool {
        defaults.string(forKey: peripheralKey).flatMap(UUID.init) != nil
    }

    // MARK: State

    /// What `SensorState.derive` takes. Glucose settings works the state out from these as time
    /// passes, since `connected` becomes `noSignal` with no event (6.6).
    public var inputs: SensorState.Inputs {
        SensorState.Inputs(
            searching: search != nil, paired: identifier != nil, cgmConnection: GlucoseSettings(defaults: defaults).cgmConnection,
            bluetoothAccess: bluetooth == nil ? .undetermined : bluetooth == .unauthorised ? .denied : .granted,
            bluetoothOff: bluetooth == .poweredOff, ended: ended, sessionFailure: sessionFailure, lastReadingAt: lastReadingAt,
            connectedSinceLaunch: connectedSinceLaunch
        )
    }

    public var status: SourceStatus {
        SourceStatus(state: .sensor(SensorState.derive(inputs, at: now())), lastReadingAt: lastReadingAt)
    }

    private var identifier: UUID? {
        defaults.string(forKey: Self.peripheralKey).flatMap(UUID.init)
    }

    private var ended: Bool {
        defaults.bool(forKey: Self.endedKey)
    }

    private func publish() {
        let status = status
        store.status = status
        published.yield(status)
    }

    // MARK: GlucoseSource

    /// Connects to the paired sensor, unless a connection is already being followed or the sensor has ended.
    public func start() {
        connect()
        publish()
    }

    /// Cancels the connection and any pending one. The identifier and the pairing stay (5.8).
    public func stop() {
        halt()
        publish()
    }

    /// Stops, then removes the identifier and the pairing. Every reading stays (3.4).
    public func disconnect() {
        halt()
        defaults.removeObject(forKey: Self.peripheralKey)
        defaults.removeObject(forKey: Self.endedKey)
        deletePairing()
        forgetSensor()
        publish()
    }

    // MARK: Pairing (6.1, 6.9)

    /// Searches for sensors in range; the first search is when the system asks for Bluetooth
    /// access. The search runs until the stream is dropped.
    public func startPairing() -> AsyncStream<FoundSensor> {
        let id = UUID()
        search = id
        publish()
        let found = link.search()
        let (stream, continuation) = AsyncStream.makeStream(of: FoundSensor.self)
        let forwarding = Task {
            for await sensor in found {
                continuation.yield(sensor)
            }
            continuation.finish()
        }
        continuation.onTermination = { [weak self] _ in
            forwarding.cancel()
            Task { await self?.searchEnded(id) }
        }
        return stream
    }

    /// Pairs with `sensor` in place of any sensor paired before, and connects when the sensor is
    /// the selected `cgm` connection. The first delivery that follows is exempt from the
    /// rule of deleted readings (7.2).
    public func confirm(_ sensor: FoundSensor) {
        halt()
        defaults.set(sensor.id.uuidString, forKey: Self.peripheralKey)
        defaults.removeObject(forKey: Self.endedKey)
        forgetSensor()
        do {
            // Empty until the decoder defines what pairing keeps; it replaces the earlier sensor's.
            let pairing = try JSONEncoder().encode(SensorPairing())
            try credentials.set(String(decoding: pairing, as: UTF8.self), for: .sensorPairing)
            try ingestor.exemptNextDelivery()
        } catch {
            log.error("sensor_pairing_not_stored", .code(Self.code(error)))
        }
        if GlucoseSettings(defaults: defaults).cgmConnection == .sensor {
            connect()
        }
        publish()
    }

    private func searchEnded(_ id: UUID) {
        guard search == id else { return }
        search = nil
        publish()
    }

    // MARK: Connection (6.4)

    private func connect() {
        guard connection == nil, !ended, let identifier else { return }
        connection = Task { [link] in
            var again = true
            while again, !Task.isCancelled {
                again = false
                for await event in link.connect(identifier) {
                    guard !Task.isCancelled else { return }
                    handle(event)
                    if case .disconnected = event {
                        again = true
                        break
                    }
                }
            }
        }
    }

    private func halt() {
        connection?.cancel()
        connection = nil
        session?.cancel()
        session = nil
    }

    private func handle(_ event: LinkEvent) {
        switch event {
        case .bluetooth(let state):
            bluetooth = state
        case .connected(let channel):
            connectedSinceLaunch = true
            log.info(GlucoseLog.sensorConnected)
            startSession(on: channel)
        case .disconnected:
            log.info(GlucoseLog.sensorDisconnected)
            session?.cancel()
            session = nil
        }
        publish()
    }

    // MARK: Reading (6.2, 6.3, 6.5, 6.7, 6.8)

    /// Runs the decoder on the open connection. Each batch of readings is ingested as it arrives,
    /// inside the wake the notification gave, with nothing held back. A session that throws, or a
    /// batch that cannot be stored, ends the session with nothing more stored; the link stays up
    /// and the next connection starts a new one.
    private func startSession(on channel: any SensorChannel) {
        session?.cancel()
        let pairing: SensorPairing
        do {
            pairing = try storedPairing()
        } catch {
            sessionFailed(error)
            return
        }
        let events = decoder.session(on: channel, pairing: pairing, since: lastReadingAt)
        session = Task {
            do {
                for try await event in events {
                    guard !Task.isCancelled else { return }
                    switch event {
                    case .readings(let points):
                        try ingest(points)
                    case .ended:
                        sensorEnded()
                        return
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                sessionFailed(error)
                publish()
            }
        }
    }

    /// One delivery of `cgm` readings (1.2).
    private func ingest(_ points: [GlucosePoint]) throws {
        guard let latest = points.map(\.time).max() else { return }
        let readings = points.map { IncomingReading(point: GlucosePoint(time: $0.time, mmol: $0.mmol, provenance: .cgm, seq: nil)) }
        try ingestor.ingest(Delivery(source: .sensor, readings: readings))
        log.info(GlucoseLog.sensorDelivery(points: points.count, readingToCommit: now().timeIntervalSince(latest)))
        lastReadingAt = max(lastReadingAt ?? latest, latest)
        sessionFailure = nil
        publish()
    }

    private func sessionFailed(_ error: any Error) {
        // Anything that is not one of the decoder's own failures is shown as not recognised.
        sessionFailure = error as? SensorReadFailure ?? .unrecognised
        log.error("sensor_session_failed", .code(Self.code(error)))
    }

    /// The sensor has reached the end of its life: nothing connects again until a new one is paired (6.8).
    private func sensorEnded() {
        defaults.set(true, forKey: Self.endedKey)
        connection?.cancel()
        connection = nil
        session = nil
        log.info("sensor_ended")
        publish()
    }

    /// What is known about the paired sensor, which a new or removed pairing makes untrue.
    private func forgetSensor() {
        lastReadingAt = nil
        sessionFailure = nil
        connectedSinceLaunch = false
    }

    // MARK: The `sensorPairing` credential

    private func storedPairing() throws -> SensorPairing {
        guard let stored = try credentials.get(.sensorPairing) else { return SensorPairing() }
        return try JSONDecoder().decode(SensorPairing.self, from: Data(stored.utf8))
    }

    private func deletePairing() {
        do {
            try credentials.delete(.sensorPairing)
        } catch {
            log.error("sensor_pairing_not_removed", .code(Self.code(error)))
        }
    }

    private static func code(_ error: any Error) -> String {
        if let failure = error as? SensorReadFailure { return failure.rawValue }
        let error = error as NSError
        return "\(error.domain).\(error.code)"
    }
}
