import Foundation
import Platform
import Records
import Synchronization
import Testing
@testable import Glucose
import WidgetShared

/// `SensorSource` against a fake link and a fake decoder (glucose 1.2, 3.4, 6.1–6.10, 7.2).
final class SensorSourceTests {
    private let db: GlucoseDatabase
    private let suite = "SensorSourceTests-\(UUID())"
    private let defaults: UserDefaults
    private let link = FakeLink()
    private let decoder = FakeDecoder()
    private let credentials = MemoryCredentials()
    private let sensor = FoundSensor(id: UUID(), name: "ABBOTT1A2B3C")
    /// A whole millisecond of the real clock, so reading times survive the database exactly.
    private let now = Date(milliseconds: Date.now.milliseconds)

    init() throws {
        db = try GlucoseDatabase()
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func makeSource(decoder: (any SensorDecoder)? = nil) -> SensorSource {
        // `UserDefaults` is thread-safe but not declared `Sendable`.
        nonisolated(unsafe) let defaults = defaults
        return SensorSource(
            link: link, decoder: decoder ?? self.decoder, ingestor: db.ingestor, credentials: credentials, defaults: defaults, log: db.lines.log
        )
    }

    /// A source with `sensor` paired and selected, connected, and its first session open.
    private func connectedSource() async throws -> SensorSource {
        let source = makeSource()
        await source.start()
        await source.confirm(sensor)
        try await until { self.link.connections.count == 1 }
        link.connections[0].events.yield(.connected(FakeChannel()))
        try await until { self.decoder.sessions.count == 1 }
        #expect(await source.conditions.connectedSinceLaunch)
        return source
    }

    private func ago(_ minutes: Double) -> Date {
        now.addingTimeInterval(-minutes * 60)
    }

    private var storedPeripheral: String? {
        defaults.string(forKey: SensorSource.peripheralKey)
    }

    private func storePairing(_ content: [UInt8] = [1, 2, 3]) throws {
        let json = try JSONEncoder().encode(SensorPairing(content: Data(content)))
        try credentials.set(String(decoding: json, as: UTF8.self), for: .sensorPairing)
    }

    // MARK: Reading (6.2, 6.3, 1.2)

    @Test func eachBatchIsIngestedAsItArrivesAsOneSensorDeliveryOfCgmReadings() async throws {
        _ = try await connectedSource()
        let session = decoder.sessions[0]

        session.events.yield(.readings([cgm(ago(2), 6.1), bgl(ago(1), 6.3)]))
        try await until { try self.db.readings().count == 2 }
        let first = try db.readings()
        #expect(first.map(\.kind) == ["cgm", "cgm"])
        #expect(first.map(\.mark) == ["sensor", "sensor"])
        #expect(first.map(\.time) == [ago(2), ago(1)])

        // The second batch is stored when it arrives, with nothing held back from the first.
        session.events.yield(.readings([cgm(ago(0), 6.5)]))
        try await until { try self.db.readings().count == 3 }
        #expect(try db.readings().last?.value == 6.5)
    }

    // MARK: Log lines (task 19)

    /// The phone checks read reconnection and the sensor's time to store (6.3, 6.4) from these lines.
    @Test func connectAndDisconnectAreLoggedAndEachDeliveryItsTimeFromTheReadingToTheCommit() async throws {
        _ = try await connectedSource()
        let read = Date(milliseconds: Date.now.milliseconds - 2_000)

        decoder.sessions[0].events.yield(.readings([cgm(read.addingTimeInterval(-60), 6.1), cgm(read, 6.2)]))
        try await until { !self.db.lines.info("sensor_delivery").isEmpty }
        link.connections[0].events.yield(.disconnected)
        try await until { self.link.connections.count == 2 }
        link.connections[1].events.yield(.connected(FakeChannel()))
        try await until { self.db.lines.info("sensor_connected").count == 2 }

        #expect(db.lines.info("sensor_disconnected") == ["event=sensor_disconnected"])
        #expect(db.lines.info("sensor_connected") == ["event=sensor_connected", "event=sensor_connected"])
        let delivery = try #require(db.lines.info("sensor_delivery").first)
        let ms = try #require(Int(delivery.dropFirst("event=sensor_delivery ms=".count)))
        // From the later reading's time, not the earlier's.
        #expect((2_000..<10_000).contains(ms), "\(delivery)")
        db.lines.expectLogFieldsOnly()
    }

    @Test func aDeliveryThatCannotBeStoredLogsNoTimeToCommit() async throws {
        _ = try await connectedSource()
        try db.refuse("INSERT", on: "reading")

        decoder.sessions[0].events.yield(.readings([cgm(ago(0), 6.1)]))
        try await Task.sleep(for: .milliseconds(100))

        #expect(db.lines.info("sensor_delivery").isEmpty)
    }

    // MARK: Cannot read (6.7)

    @Test func aSessionThatThrowsStoresNothingAndTheNextConnectionStartsANewOne() async throws {
        let source = try await connectedSource()

        decoder.sessions[0].events.finish(throwing: SensorReadFailure.refused)
        try await until { await source.conditions.failure == .refused }
        #expect(try db.readings().isEmpty)
        var statuses = source.statuses.makeAsyncIterator()
        #expect(await statuses.next()?.state == .sensor(.cannotRead(.refused)))

        // The link stays up: no new connect, and the connection is not cancelled.
        try await Task.sleep(for: .milliseconds(50))
        #expect(link.connections.count == 1)
        #expect(!link.isTerminated(0))

        link.connections[0].events.yield(.disconnected)
        try await until { self.link.connections.count == 2 }
        link.connections[1].events.yield(.connected(FakeChannel()))
        try await until { self.decoder.sessions.count == 2 }

        // A reading read after the failure clears it.
        decoder.sessions[1].events.yield(.readings([cgm(ago(0), 6.0)]))
        try await until { await source.conditions.failure == nil }
    }

    @Test func untilTheDecoderExistsAPairedSensorCannotBeReadAndStoresNothing() async throws {
        let source = makeSource(decoder: UnreadableSensorDecoder())
        await source.start()
        await source.confirm(sensor)
        try await until { self.link.connections.count == 1 }
        link.connections[0].events.yield(.connected(FakeChannel()))

        try await until { await source.conditions.failure == .unrecognised }
        var statuses = source.statuses.makeAsyncIterator()
        #expect(await statuses.next()?.state == .sensor(.cannotRead(.unrecognised)))
        #expect(try db.readings().isEmpty)
    }

    // MARK: Ended (6.8)

    @Test func anEndedSensorIsNotReconnectedUntilANewSensorIsPaired() async throws {
        let source = try await connectedSource()

        decoder.sessions[0].events.yield(.ended)
        try await until { await source.conditions.ended }
        try await until { self.link.isTerminated(0) }
        link.connections[0].events.yield(.disconnected)
        try await Task.sleep(for: .milliseconds(50))
        #expect(link.connections.count == 1)

        // Nor after a relaunch.
        let relaunched = makeSource()
        await relaunched.start()
        #expect(await relaunched.conditions.ended)
        try await Task.sleep(for: .milliseconds(50))
        #expect(link.connections.count == 1)

        let next = FoundSensor(id: UUID(), name: "ABBOTT4D5E6F")
        await source.confirm(next)
        #expect(await !source.conditions.ended)
        try await until { self.link.connections.count == 2 }
        #expect(link.connections[1].id == next.id)
    }

    // MARK: Breaks and reconnection (6.4, 6.5)

    @Test func eachSessionStartsFromTheLastReadingReadFromTheSensor() async throws {
        let source = try await connectedSource()
        #expect(decoder.sessions[0].since == nil)

        decoder.sessions[0].events.yield(.readings([cgm(ago(3), 6.0), cgm(ago(1), 6.2)]))
        try await until { try self.db.readings().count == 2 }
        link.connections[0].events.yield(.disconnected)
        try await until { self.link.connections.count == 2 }
        link.connections[1].events.yield(.connected(FakeChannel()))
        try await until { self.decoder.sessions.count == 2 }
        #expect(decoder.sessions[1].since == ago(1))
        #expect(await source.conditions.lastReadingAt == ago(1))

        // A relaunch starts from the same time.
        #expect(await makeSource().conditions.lastReadingAt == ago(1))
    }

    @Test func afterEveryDisconnectionConnectIsIssuedAgainForTheStoredIdentifier() async throws {
        defaults.set(sensor.id.uuidString, forKey: SensorSource.peripheralKey)
        let source = makeSource()
        await source.start()

        for cycle in 0..<3 {
            try await until { self.link.connections.count == cycle + 1 }
            link.connections[cycle].events.yield(.bluetooth(.poweredOn))
            link.connections[cycle].events.yield(.connected(FakeChannel()))
            link.connections[cycle].events.yield(.disconnected)
        }
        try await until { self.link.connections.count == 4 }
        #expect(link.connections.map(\.id) == Array(repeating: sensor.id, count: 4))

        link.connections[3].events.yield(.bluetooth(.poweredOff))
        try await until { await source.conditions.bluetooth == .poweredOff }
    }

    @Test func aSessionIsGivenTheStoredPairing() async throws {
        defaults.set(sensor.id.uuidString, forKey: SensorSource.peripheralKey)
        try storePairing([7, 8, 9])
        let source = makeSource()
        await source.start()
        try await until { self.link.connections.count == 1 }
        link.connections[0].events.yield(.connected(FakeChannel()))
        try await until { self.decoder.sessions.count == 1 }
        #expect(decoder.sessions[0].pairing == SensorPairing(content: Data([7, 8, 9])))
    }

    // MARK: Pairing (6.1, 6.9, 7.2)

    @Test func aSearchRunsUntilItsListenerStops() async throws {
        let source = makeSource()
        let found = await source.startPairing()
        #expect(await source.conditions.searching)

        let names = Recorder<String>()
        let sheet = Task { for await sensor in found { names.add(sensor.name) } }
        link.found(sensor)
        try await until { names.values == [self.sensor.name] }

        sheet.cancel()
        try await until { await !source.conditions.searching }
        try await until { self.link.searchesEnded == 1 }
    }

    @Test func confirmingStoresTheIdentifierReplacesThePairingExemptsAndConnects() async throws {
        let earlier = FoundSensor(id: UUID(), name: "ABBOTT000000")
        let source = makeSource()
        await source.start()
        await source.confirm(earlier)
        try await until { self.link.connections.count == 1 }
        try storePairing()
        try db.ingest(.sensor, [cgm(ago(5), 6.0)])
        #expect(try !db.isExempt())

        await source.confirm(sensor)
        #expect(storedPeripheral == sensor.id.uuidString)
        #expect(try credentials.get(.sensorPairing) == nil)
        #expect(try db.isExempt())
        try await until { self.link.connections.count == 2 }
        #expect(link.connections[1].id == sensor.id)
        // The earlier sensor's connection is cancelled.
        #expect(link.isTerminated(0))
    }

    @Test func pairingWhileLibreLinkUpIsSelectedConnectsOnlyOnceTheSensorIsSelected() async throws {
        let source = makeSource()
        await source.confirm(sensor)
        #expect(storedPeripheral == sensor.id.uuidString)
        try await Task.sleep(for: .milliseconds(50))
        #expect(link.connections.isEmpty)
        var statuses = source.statuses.makeAsyncIterator()
        #expect(await statuses.next()?.state == .sensor(.notSelected))

        await source.start()
        try await until { self.link.connections.count == 1 }
        #expect(link.connections[0].id == sensor.id)
    }

    // MARK: Stop and disconnect (5.8, 3.4)

    @Test func stopCancelsAPendingConnectAndKeepsTheIdentifierAndPairing() async throws {
        let source = makeSource()
        await source.start()
        await source.confirm(sensor)
        try await until { self.link.connections.count == 1 }
        try storePairing()

        await source.stop()
        try await until { self.link.isTerminated(0) }
        #expect(storedPeripheral == sensor.id.uuidString)
        #expect(try credentials.get(.sensorPairing) != nil)
        var statuses = source.statuses.makeAsyncIterator()
        #expect(await statuses.next()?.state == .sensor(.notSelected))
    }

    @Test func stopCancelsTheConnection() async throws {
        let source = try await connectedSource()
        await source.stop()
        try await until { self.link.isTerminated(0) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(link.connections.count == 1)
    }

    @Test func disconnectRemovesTheIdentifierAndPairingAndKeepsEveryReading() async throws {
        let source = try await connectedSource()
        decoder.sessions[0].events.yield(.readings([cgm(ago(1), 6.2)]))
        try await until { try self.db.readings().count == 1 }
        try storePairing()

        await source.disconnect()
        try await until { self.link.isTerminated(0) }
        #expect(storedPeripheral == nil)
        #expect(try credentials.get(.sensorPairing) == nil)
        #expect(try db.readings().count == 1)
        #expect(await !source.conditions.paired)
        var statuses = source.statuses.makeAsyncIterator()
        #expect(await statuses.next()?.state == .sensor(.notPaired))
    }
}

// MARK: Fakes

/// A link whose connections and searches the test drives.
final class FakeLink: SensorLink {
    struct Connection: Sendable {
        let id: UUID
        let events: AsyncStream<LinkEvent>.Continuation
    }

    private let made = Mutex<[Connection]>([])
    private let terminated = Mutex<Set<Int>>([])
    private let searches = Mutex<[AsyncStream<FoundSensor>.Continuation]>([])
    private let ended = Mutex(0)

    var connections: [Connection] { made.withLock { $0 } }
    var searchesEnded: Int { ended.withLock { $0 } }

    /// Whether connection `index`'s stream has ended: cancelled by the source, or finished.
    func isTerminated(_ index: Int) -> Bool {
        terminated.withLock { $0.contains(index) }
    }

    /// Publishes `sensor` to every search running.
    func found(_ sensor: FoundSensor) {
        for search in searches.withLock({ $0 }) {
            search.yield(sensor)
        }
    }

    func search() -> AsyncStream<FoundSensor> {
        let (stream, continuation) = AsyncStream<FoundSensor>.makeStream()
        continuation.onTermination = { _ in self.endSearch() }
        searches.withLock { $0.append(continuation) }
        return stream
    }

    func connect(_ id: UUID) -> AsyncStream<LinkEvent> {
        let (stream, continuation) = AsyncStream<LinkEvent>.makeStream()
        let index = made.withLock { made in
            made.append(Connection(id: id, events: continuation))
            return made.count - 1
        }
        continuation.onTermination = { _ in self.terminate(index) }
        return stream
    }

    private func terminate(_ index: Int) {
        _ = terminated.withLock { $0.insert(index) }
    }

    private func endSearch() {
        ended.withLock { $0 += 1 }
    }
}

/// A decoder whose sessions the test drives.
final class FakeDecoder: SensorDecoder {
    struct Session: Sendable {
        let pairing: SensorPairing
        let since: Date?
        let events: AsyncThrowingStream<SensorEvent, Error>.Continuation
    }

    private let made = Mutex<[Session]>([])

    var sessions: [Session] { made.withLock { $0 } }

    func session(on channel: any SensorChannel, pairing: SensorPairing, since: Date?) -> AsyncThrowingStream<SensorEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<SensorEvent, Error>.makeStream()
        made.withLock { $0.append(Session(pairing: pairing, since: since, events: continuation)) }
        return stream
    }
}

struct FakeChannel: SensorChannel {
    func write(_ data: Data, to characteristic: String) async throws {}

    func notifications(from characteristic: String) -> AsyncStream<Data> {
        AsyncStream { $0.finish() }
    }
}

/// Credentials kept in memory, as `swift test` has no Keychain access group.
final class MemoryCredentials: CredentialStore {
    private let secrets = Mutex<[CredentialKey: String]>([:])

    func set(_ secret: String, for key: CredentialKey) throws {
        secrets.withLock { $0[key] = secret }
    }

    func get(_ key: CredentialKey) throws -> String? {
        secrets.withLock { $0[key] }
    }

    func delete(_ key: CredentialKey) throws {
        _ = secrets.withLock { $0.removeValue(forKey: key) }
    }
}

final class Recorder<Value: Sendable>: Sendable {
    private let items = Mutex<[Value]>([])

    var values: [Value] { items.withLock { $0 } }

    func add(_ value: Value) {
        items.withLock { $0.append(value) }
    }
}

/// Waits until `condition` holds, or records an issue after 5 seconds.
func until(
    _ condition: () async throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while try await !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("Not met within 5 seconds", sourceLocation: sourceLocation)
            return
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}
