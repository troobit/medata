import Foundation
import Platform
import WidgetShared

/// The FreeStyle Libre 3+ read directly (glucose design, Sensor): pairing, selection, state, and
/// turning decoded readings into deliveries. Nothing here calls or needs the vendor's app, and no
/// network API is reachable from it (6.10).
public actor SensorSource: GlucoseSource {
    /// The key in `UserDefaults` holding the paired peripheral's identifier.
    static let peripheralKey = "glucose.sensor.peripheral"
    /// The key holding whether the paired sensor has ended (6.8).
    static let endedKey = "glucose.sensor.ended"

    public nonisolated let id = SourceID.sensor
    public nonisolated let statuses: AsyncStream<SourceStatus>
    /// What the sensor's state is derived from. Glucose settings derives it again as time passes,
    /// so `Connected` becomes `No signal` with no event (6.6).
    public private(set) var conditions: SensorConditions

    private nonisolated let continuation: AsyncStream<SourceStatus>.Continuation
    private let link: any SensorLink
    private let decoder: any SensorDecoder
    private let ingestor: GlucoseIngestor
    private let credentials: any CredentialStore
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let stored: SourceDefaults
    private let log: Log
    /// Whether the sensor is the `cgm` connection: set by `start`, cleared by `stop` (5.8).
    private var selected = false
    /// Connecting, reading and reconnecting the paired sensor, while selected.
    private var connection: Task<Void, Never>?
    /// The pairing search running, so a search that ends late does not end a newer one.
    private var search: UUID?

    public init(
        link: any SensorLink, decoder: any SensorDecoder, ingestor: GlucoseIngestor,
        credentials: any CredentialStore = Credentials(), defaults: UserDefaults = .standard, log: Log = Log(category: "glucose")
    ) {
        self.log = log
        self.link = link
        self.decoder = decoder
        self.ingestor = ingestor
        self.credentials = credentials
        self.defaults = defaults
        let stored = SourceDefaults(.sensor, defaults: defaults)
        let conditions = SensorConditions(
            paired: defaults.string(forKey: Self.peripheralKey) != nil, ended: defaults.bool(forKey: Self.endedKey),
            lastReadingAt: stored.status?.lastReadingAt
        )
        let (statuses, continuation) = AsyncStream.makeStream(of: SourceStatus.self, bufferingPolicy: .bufferingNewest(1))
        continuation.yield(Self.status(conditions, selected: false))
        self.stored = stored
        self.conditions = conditions
        self.statuses = statuses
        self.continuation = continuation
    }

    /// Whether a sensor is paired, read before the source exists: the app creates the central at
    /// launch only then (6.4).
    public static func isPaired(in defaults: UserDefaults) -> Bool {
        defaults.string(forKey: peripheralKey) != nil
    }

    // MARK: GlucoseSource

    /// Selects the sensor and connects to the paired one, unless it has ended.
    public func start() {
        selected = true
        connectIfReady()
        publish()
    }

    /// Cancels the connection and any pending connect; the identifier and the `sensorPairing`
    /// credential stay (5.8).
    public func stop() {
        selected = false
        cancelConnection()
        publish()
    }

    /// Cancels the connection, then removes the identifier and the `sensorPairing` credential.
    /// Every reading stays (3.4). The `cgm` connection is the user's and is left as it is.
    public func disconnect() {
        cancelConnection()
        defaults.removeObject(forKey: Self.peripheralKey)
        defaults.removeObject(forKey: Self.endedKey)
        deletePairing()
        conditions.paired = false
        conditions.ended = false
        conditions.failure = nil
        publish()
    }

    // MARK: Pairing (6.1, 6.9)

    /// Searches for Libre 3+ sensors in range, creating the central and so asking for Bluetooth
    /// access. The search runs until the caller stops listening.
    public func startPairing() -> AsyncStream<FoundSensor> {
        let token = UUID()
        search = token
        conditions.searching = true
        publish()
        let found = link.search()
        let (stream, continuation) = AsyncStream<FoundSensor>.makeStream()
        let forwarding = Task {
            for await sensor in found {
                continuation.yield(sensor)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in
            forwarding.cancel()
            Task { await self.searchEnded(token) }
        }
        return stream
    }

    /// Pairs `sensor`, replacing any earlier pairing and its `sensorPairing` credential, exempts
    /// the next delivery from the delivered-through time (7.2), and connects if selected.
    public func confirm(_ sensor: FoundSensor) {
        cancelConnection()
        defaults.set(sensor.id.uuidString, forKey: Self.peripheralKey)
        defaults.removeObject(forKey: Self.endedKey)
        deletePairing()
        conditions.paired = true
        conditions.ended = false
        conditions.failure = nil
        do {
            try ingestor.exemptNextDelivery()
        } catch {
            log.error("sensor_exempt_failed", .code(Self.code(error)))
        }
        connectIfReady()
        publish()
    }

    private func searchEnded(_ token: UUID) {
        guard search == token else { return }
        search = nil
        conditions.searching = false
        publish()
    }

    // MARK: Connection (6.2, 6.4)

    private var peripheral: UUID? {
        defaults.string(forKey: Self.peripheralKey).flatMap(UUID.init(uuidString:))
    }

    private func connectIfReady() {
        guard selected, connection == nil, !conditions.ended, let peripheral else { return }
        connection = Task { await connect(to: peripheral) }
    }

    private func cancelConnection() {
        connection?.cancel()
        connection = nil
    }

    /// Connects, reads a session on each connection, and connects again after every disconnect,
    /// leaving the connect pending until the sensor is in range. Ends when cancelled.
    private func connect(to peripheral: UUID) async {
        while !Task.isCancelled {
            var session: Task<Void, Never>?
            events: for await event in link.connect(peripheral) {
                switch event {
                case .bluetooth(let state):
                    conditions.bluetooth = state
                    publish()
                case .connected(let channel):
                    log.info("sensor_connected")
                    conditions.connectedSinceLaunch = true
                    publish()
                    session = Task { await read(on: channel) }
                case .disconnected:
                    log.info("sensor_disconnected")
                    break events
                }
            }
            session?.cancel()
        }
    }

    // MARK: Reading (6.3, 6.5, 6.7, 6.8)

    /// One session, from the last reading read (6.5). Each batch is ingested as it arrives, with
    /// no timer, batch or queue before `ingest` (6.3).
    private func read(on channel: any SensorChannel) async {
        let pairing: SensorPairing
        do {
            pairing = try storedPairing() ?? SensorPairing(content: Data())
        } catch {
            log.error("sensor_pairing_unreadable", .code(Self.code(error)))
            return
        }
        do {
            for try await event in decoder.session(on: channel, pairing: pairing, since: conditions.lastReadingAt) {
                switch event {
                case .readings(let points):
                    store(points)
                case .ended:
                    end()
                    return
                }
            }
        } catch is CancellationError {
            return
        } catch {
            // Nothing from the session is stored after the throw; the link stays up and a new
            // session starts at the next connection.
            conditions.failure = error as? SensorReadFailure ?? .unrecognised
            publish()
        }
    }

    /// Ingests one batch as one `sensor` delivery of `cgm` readings (1.2). On a throw nothing is
    /// stored and the last reading read stays, so the next session asks for these again. Logs the
    /// time from the latest reading's time to the commit, which 6.3 bounds at 10 seconds.
    private func store(_ points: [GlucosePoint]) {
        guard let latest = points.map(\.time).max() else { return }
        let readings = points.map { IncomingReading(point: GlucosePoint(time: $0.time, mmol: $0.mmol, provenance: .cgm, seq: nil)) }
        do {
            try ingestor.ingest(Delivery(source: .sensor, readings: readings))
        } catch {
            if error as? SourceFailure == .unrecognised {
                conditions.failure = .unrecognised
                publish()
            }
            return
        }
        log.info("sensor_delivery", .ms(Int((Date.now.timeIntervalSince(latest) * 1000).rounded())))
        conditions.failure = nil
        conditions.lastReadingAt = max(conditions.lastReadingAt ?? latest, latest)
        publish()
    }

    /// The paired sensor has ended: no reconnection until a new sensor is paired (6.8).
    private func end() {
        conditions.ended = true
        defaults.set(true, forKey: Self.endedKey)
        cancelConnection()
        publish()
    }

    // MARK: Pairing credential

    private func storedPairing() throws -> SensorPairing? {
        try credentials.get(.sensorPairing).map { try JSONDecoder().decode(SensorPairing.self, from: Data($0.utf8)) }
    }

    private func deletePairing() {
        do {
            try credentials.delete(.sensorPairing)
        } catch {
            log.error("sensor_pairing_delete_failed", .code(Self.code(error)))
        }
    }

    // MARK: Status

    /// Keeps the status for the next launch and hands it to Glucose settings.
    private func publish() {
        let status = Self.status(conditions, selected: selected)
        stored.status = status
        continuation.yield(status)
    }

    private static func status(_ conditions: SensorConditions, selected: Bool) -> SourceStatus {
        let state = SensorState.derive(conditions, cgmConnection: selected ? .sensor : .libreLinkUp, at: .now)
        return SourceStatus(state: .sensor(state), lastReadingAt: conditions.lastReadingAt)
    }

    private static func code(_ error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain).\(error.code)"
    }
}
