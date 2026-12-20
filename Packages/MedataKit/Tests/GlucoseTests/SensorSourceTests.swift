import Foundation
import Platform
import Synchronization
import Testing
import WidgetShared
@testable import Glucose

/// The sensor source against a fake link and a fake decoder (glucose 1.2, 3.4, 6.1–6.9, 7.2).
final class SensorSourceTests {
    private let database: GlucoseDatabase
    private let suite = "SensorSourceTests-\(UUID())"
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let link = FakeLink()
    private let decoder = FakeDecoder()
    private let credentials = MemoryCredentials()
    private let sensor = FoundSensor(id: UUID(), name: "ABBOTT1")

    init() throws {
        database = try GlucoseDatabase()
        defaults = try #require(UserDefaults(suiteName: suite))
        GlucoseSettings(cgmConnection: .sensor).save(to: defaults)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func source() -> SensorSource {
        SensorSource(ingestor: database.ingestor, link: link, decoder: decoder, credentials: credentials, defaults: defaults) { base }
    }

    /// A source paired with `sensor` and connected, with its first session open.
    private func connectedSource() async throws -> SensorSource {
        let source = source()
        await source.confirm(sensor)
        try await eventually { self.link.connects.count == 1 }
        link.send(.connected(FakeChannel()))
        try await eventually { self.decoder.sessions.count == 1 }
        return source
    }

    private func point(_ mmol: Double, at time: Date, _ provenance: Provenance = .cgm) -> GlucosePoint {
        GlucosePoint(time: time, mmol: mmol, provenance: provenance, seq: nil)
    }

    private func state(of source: SensorSource) async -> SourceState {
        await source.status.state
    }

    // MARK: Reading (1.2, 6.2, 6.3)

    @Test func eachBatchIsIngestedAsItArrives() async throws {
        let source = try await connectedSource()

        decoder.send(.readings([point(6.1, at: base), point(6.2, at: base + 60)]))
        try await eventually { try self.database.readings().count == 2 }
        decoder.send(.readings([point(6.3, at: base + 120)]))
        try await eventually { try self.database.readings().count == 3 }

        #expect(try database.readings().map(\.value) == [6.1, 6.2, 6.3])
        #expect(await source.status.lastReadingAt == base + 120)
    }

    @Test func readingsAreStoredAsCgmFromTheSensor() async throws {
        _ = try await connectedSource()

        decoder.send(.readings([point(6.1, at: base, .bgl)]))
        try await eventually { try self.database.readings().count == 1 }

        let reading = try #require(try database.readings().first)
        #expect(reading.kind == "cgm")
        #expect(reading.mark == "sensor")
    }

    @Test func aBatchIsOneDelivery() async throws {
        _ = try await connectedSource()
        try database.ingest(.libreLinkUp, [cgm(5.0, at: base + 600)])

        // One delivery is stored whole or not at all: a reading that cannot be one refuses the batch.
        decoder.send(.readings([point(6.1, at: base + 660), point(-1, at: base + 720)]))
        try await eventually { self.decoder.sessions.count == 1 && self.decoder.finished == 1 }

        #expect(try database.readings().count == 1)
    }

    // MARK: Cannot read (6.7)

    @Test func aSessionThatThrowsStoresNothingAndGivesCannotReadWithTheFailure() async throws {
        let source = try await connectedSource()

        decoder.fail(SensorReadFailure.refused)
        try await eventually { await self.state(of: source) == .sensor(.cannotRead(.refused)) }

        #expect(try database.readings().isEmpty)
        // The link stays up: no new connection was asked for and the old one was not dropped.
        #expect(link.connects.count == 1)
        #expect(link.dropped == 0)
    }

    @Test func aNewSessionStartsAtTheNextConnectionAndAReadingClearsTheFailure() async throws {
        let source = try await connectedSource()
        decoder.fail(SensorReadFailure.unrecognised)
        try await eventually { await self.state(of: source) == .sensor(.cannotRead(.unrecognised)) }

        link.send(.disconnected)
        try await eventually { self.link.connects.count == 2 }
        link.send(.connected(FakeChannel()))
        try await eventually { self.decoder.sessions.count == 2 }
        decoder.send(.readings([point(6.1, at: base)]))

        try await eventually { await self.state(of: source) == .sensor(.connected) }
    }

    @Test func anErrorThatIsNotTheDecodersIsShownAsUnrecognised() async throws {
        let source = try await connectedSource()

        decoder.fail(CocoaError(.fileNoSuchFile))

        try await eventually { await self.state(of: source) == .sensor(.cannotRead(.unrecognised)) }
    }

    @Test func aBatchThatCannotBeStoredEndsTheSessionAsUnrecognised() async throws {
        let source = try await connectedSource()

        decoder.send(.readings([point(.nan, at: base)]))

        try await eventually { await self.state(of: source) == .sensor(.cannotRead(.unrecognised)) }
        #expect(try database.readings().isEmpty)
        #expect(await source.status.lastReadingAt == nil)
    }

    @Test func thePendingDecoderGivesCannotReadAndStoresNothing() async throws {
        let source = SensorSource(
            ingestor: database.ingestor, link: link, decoder: PendingSensorDecoder(), credentials: credentials, defaults: defaults
        ) { base }
        await source.confirm(sensor)
        try await eventually { self.link.connects.count == 1 }

        link.send(.connected(FakeChannel()))

        try await eventually { await self.state(of: source) == .sensor(.cannotRead(.unrecognised)) }
        #expect(try database.readings().isEmpty)
    }

    // MARK: Ended (6.8)

    @Test func endedIsKeptForThePairedSensorAndStopsReconnection() async throws {
        let source = try await connectedSource()

        decoder.send(.ended)
        try await eventually { await self.state(of: source) == .sensor(.ended) }

        #expect(defaults.bool(forKey: "glucose.source.sensor.ended"))
        try await eventually { self.link.dropped == 1 }
        await source.start()
        try await settle()
        #expect(link.connects.count == 1)
        // A source made at the next launch reads the same.
        #expect(await state(of: self.source()) == .sensor(.ended))
    }

    @Test func pairingANewSensorClearsEnded() async throws {
        let source = try await connectedSource()
        decoder.send(.ended)
        try await eventually { await self.state(of: source) == .sensor(.ended) }

        let next = FoundSensor(id: UUID(), name: "ABBOTT2")
        await source.confirm(next)

        try await eventually { self.link.connects == [self.sensor.id, next.id] }
        #expect(!defaults.bool(forKey: "glucose.source.sensor.ended"))
        #expect(await state(of: source) == .sensor(.searching))
    }

    // MARK: Break (6.5)

    @Test func eachSessionAsksFromTheLastReadingReadAndFromNothingBeforeAny() async throws {
        _ = try await connectedSource()
        #expect(decoder.sessions[0].since == nil)

        decoder.send(.readings([point(6.1, at: base + 60), point(6.0, at: base)]))
        try await eventually { try self.database.readings().count == 2 }
        link.send(.disconnected)
        try await eventually { self.link.connects.count == 2 }
        link.send(.connected(FakeChannel()))
        try await eventually { self.decoder.sessions.count == 2 }

        #expect(decoder.sessions[1].since == base + 60)
    }

    @Test func theLastReadingTimeSurvivesARelaunch() async throws {
        _ = try await connectedSource()
        decoder.send(.readings([point(6.1, at: base)]))
        try await eventually { try self.database.readings().count == 1 }

        let relaunched = source()
        await relaunched.start()
        try await eventually { self.link.connects.count == 2 }
        link.send(.connected(FakeChannel()))
        try await eventually { self.decoder.sessions.count == 2 }

        #expect(decoder.sessions[1].since == base)
        #expect(await relaunched.status.lastReadingAt == base)
    }

    // MARK: Reconnection (6.4)

    @Test func connectIsIssuedAgainAfterEveryDisconnection() async throws {
        _ = try await connectedSource()

        for count in 2...4 {
            link.send(.disconnected)
            try await eventually { self.link.connects.count == count }
        }

        #expect(link.connects == Array(repeating: sensor.id, count: 4))
    }

    @Test func startIsSafeToCallAgain() async throws {
        let source = try await connectedSource()

        await source.start()
        await source.start()
        try await settle()

        #expect(link.connects.count == 1)
    }

    @Test func startWithNoSensorPairedConnectsToNothing() async throws {
        let source = source()

        await source.start()
        try await settle()

        #expect(link.connects.isEmpty)
        #expect(await state(of: source) == .sensor(.notPaired))
    }

    // MARK: Pairing (6.1, 6.9, 7.2)

    @Test func confirmStoresTheIdentifierSetsTheExemptionAndConnects() async throws {
        let source = source()

        await source.confirm(sensor)

        try await eventually { self.link.connects == [self.sensor.id] }
        #expect(defaults.string(forKey: "glucose.sensor.peripheral") == sensor.id.uuidString)
        #expect(try database.state().exemptNextDelivery)
        #expect(try credentials.pairing() == SensorPairing())
    }

    @Test func confirmReplacesAnEarlierPairingAndItsCredential() async throws {
        let source = try await connectedSource()
        decoder.send(.readings([point(6.1, at: base)]))
        try await eventually { try self.database.readings().count == 1 }
        try credentials.set(#"{"content":"b2xk"}"#, for: .sensorPairing)

        let next = FoundSensor(id: UUID(), name: "ABBOTT2")
        await source.confirm(next)

        try await eventually { self.link.connects == [self.sensor.id, next.id] }
        #expect(link.dropped == 1)
        #expect(defaults.string(forKey: "glucose.sensor.peripheral") == next.id.uuidString)
        #expect(try credentials.pairing() == SensorPairing())
        // The new sensor has given no reading; the earlier sensor's readings stay.
        #expect(await source.status.lastReadingAt == nil)
        #expect(try database.readings().count == 1)
        link.send(.connected(FakeChannel()))
        try await eventually { self.decoder.sessions.count == 2 }
        #expect(decoder.sessions[1].since == nil)
    }

    @Test func confirmWhileLibreLinkUpIsSelectedPairsWithoutConnecting() async throws {
        GlucoseSettings(cgmConnection: .libreLinkUp).save(to: defaults)
        let source = source()

        await source.confirm(sensor)
        try await settle()

        #expect(link.connects.isEmpty)
        #expect(defaults.string(forKey: "glucose.sensor.peripheral") == sensor.id.uuidString)
        #expect(await state(of: source) == .sensor(.notSelected))
    }

    @Test func theSessionIsGivenTheStoredPairing() async throws {
        let source = source()
        await source.confirm(sensor)
        try await eventually { self.link.connects.count == 1 }
        let kept = SensorPairing(content: Data("kept".utf8))
        try credentials.set(String(decoding: JSONEncoder().encode(kept), as: UTF8.self), for: .sensorPairing)

        link.send(.connected(FakeChannel()))
        try await eventually { self.decoder.sessions.count == 1 }

        #expect(decoder.sessions[0].pairing == kept)
    }

    @Test func aPairingSearchShowsWhatTheLinkFindsAndIsSearchingUntilDropped() async throws {
        let source = source()

        var found: AsyncStream<FoundSensor>? = await source.startPairing()
        #expect(await state(of: source) == .sensor(.searching))
        link.find(sensor)
        var iterator = found?.makeAsyncIterator()
        #expect(await iterator?.next() == sensor)

        iterator = nil
        found = nil
        try await eventually { await self.state(of: source) == .sensor(.notPaired) }
        try await eventually { self.link.searchesEnded == 1 }
    }

    // MARK: Stop and disconnect (3.4, 5.8)

    @Test func stopCancelsTheConnectionAndKeepsTheIdentifierAndThePairing() async throws {
        let source = try await connectedSource()

        await source.stop()

        try await eventually { self.link.dropped == 1 && self.decoder.finished == 1 }
        try await settle()
        #expect(link.connects.count == 1)
        #expect(defaults.string(forKey: "glucose.sensor.peripheral") == sensor.id.uuidString)
        #expect(try credentials.pairing() == SensorPairing())
    }

    @Test func stopCancelsAPendingConnect() async throws {
        let source = source()
        await source.confirm(sensor)
        try await eventually { self.link.connects.count == 1 }

        await source.stop()

        try await eventually { self.link.dropped == 1 }
    }

    @Test func startAfterStopConnectsAgain() async throws {
        let source = try await connectedSource()
        await source.stop()

        await source.start()

        try await eventually { self.link.connects.count == 2 }
    }

    @Test func disconnectRemovesTheIdentifierAndThePairingAndKeepsEveryReading() async throws {
        let source = try await connectedSource()
        decoder.send(.readings([point(6.1, at: base)]))
        try await eventually { try self.database.readings().count == 1 }

        await source.disconnect()

        try await eventually { self.link.dropped == 1 }
        #expect(defaults.string(forKey: "glucose.sensor.peripheral") == nil)
        #expect(try credentials.get(.sensorPairing) == nil)
        #expect(try database.readings().count == 1)
        #expect(await source.status == SourceStatus(state: .sensor(.notPaired)))
    }

    // MARK: State

    @Test func bluetoothStatesFromTheLinkReachTheState() async throws {
        let source = source()
        await source.confirm(sensor)
        try await eventually { self.link.connects.count == 1 }

        link.send(.bluetooth(.poweredOff))
        try await eventually { await self.state(of: source) == .sensor(.bluetoothOff) }
        link.send(.bluetooth(.unauthorised))
        try await eventually { await self.state(of: source) == .sensor(.bluetoothDenied) }
        link.send(.bluetooth(.poweredOn))
        try await eventually { await self.state(of: source) == .sensor(.searching) }
    }

    @Test func eachChangeIsPublishedAndKeptForTheNextLaunch() async throws {
        let source = try await connectedSource()
        decoder.send(.readings([point(6.1, at: base)]))
        try await eventually { try self.database.readings().count == 1 }

        let expected = SourceStatus(state: .sensor(.connected), lastReadingAt: base)
        try await eventually { SourceStatusStore(.sensor, defaults: self.defaults).status == expected }
        var statuses = source.statuses.makeAsyncIterator()
        #expect(await statuses.next() == expected)
    }

    @Test func theNameMatchIsTheLibre3Name() {
        #expect(SensorName.matches("ABBOTT3MH00ABCDE"))
        #expect(!SensorName.matches("Libre"))
    }
}

// MARK: - Fakes

/// Waits until `condition` holds, for up to five seconds.
private func eventually(
    _ condition: @escaping () async throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    for _ in 0..<500 {
        if try await condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("the condition never held", sourceLocation: sourceLocation)
}

/// Long enough for something that should not happen to have happened.
private func settle() async throws {
    try await Task.sleep(for: .milliseconds(100))
}

/// A link whose connections the test drives.
private final class FakeLink: SensorLink {
    private struct State {
        var connects: [UUID] = []
        var events: [AsyncStream<LinkEvent>.Continuation] = []
        var dropped = 0
        var searches: [AsyncStream<FoundSensor>.Continuation] = []
        var searchesEnded = 0
    }

    private let state = Mutex(State())

    /// The identifier of every `connect`, in order.
    var connects: [UUID] { state.withLock { $0.connects } }
    /// How many connections the source dropped by cancelling.
    var dropped: Int { state.withLock { $0.dropped } }
    var searchesEnded: Int { state.withLock { $0.searchesEnded } }

    func connect(_ id: UUID) -> AsyncStream<LinkEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: LinkEvent.self)
        continuation.onTermination = { [weak self] termination in
            if case .cancelled = termination { self?.state.withLock { $0.dropped += 1 } }
        }
        state.withLock {
            $0.connects.append(id)
            $0.events.append(continuation)
        }
        return stream
    }

    func search() -> AsyncStream<FoundSensor> {
        let (stream, continuation) = AsyncStream.makeStream(of: FoundSensor.self)
        continuation.onTermination = { [weak self] _ in self?.state.withLock { $0.searchesEnded += 1 } }
        state.withLock { $0.searches.append(continuation) }
        return stream
    }

    /// Sends an event on the latest connection.
    func send(_ event: LinkEvent) {
        _ = state.withLock { $0.events.last }?.yield(event)
    }

    func find(_ sensor: FoundSensor) {
        _ = state.withLock { $0.searches.last }?.yield(sensor)
    }
}

/// A decoder whose sessions the test drives.
private final class FakeDecoder: SensorDecoder {
    struct Session {
        let pairing: SensorPairing
        let since: Date?
    }

    private struct State {
        var sessions: [Session] = []
        var events: [AsyncThrowingStream<SensorEvent, any Error>.Continuation] = []
        var finished = 0
    }

    private let state = Mutex(State())

    var sessions: [Session] { state.withLock { $0.sessions } }
    /// How many sessions the source stopped reading.
    var finished: Int { state.withLock { $0.finished } }

    func session(on channel: any SensorChannel, pairing: SensorPairing, since: Date?) -> AsyncThrowingStream<SensorEvent, any Error> {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: SensorEvent.self)
        continuation.onTermination = { [weak self] _ in self?.state.withLock { $0.finished += 1 } }
        state.withLock {
            $0.sessions.append(Session(pairing: pairing, since: since))
            $0.events.append(continuation)
        }
        return stream
    }

    /// Sends an event on the latest session.
    func send(_ event: SensorEvent) {
        _ = state.withLock { $0.events.last }?.yield(event)
    }

    /// Makes the latest session throw.
    func fail(_ error: any Error) {
        state.withLock { $0.events.last }?.finish(throwing: error)
    }
}

private struct FakeChannel: SensorChannel {
    func write(_ data: Data, to characteristic: String) async throws {}

    func notifications(from characteristic: String) -> AsyncStream<Data> {
        AsyncStream { $0.finish() }
    }
}

/// Credentials held in memory: the Keychain needs the app's entitlements.
private final class MemoryCredentials: CredentialStore {
    private let secrets = Mutex<[CredentialKey: String]>([:])

    func set(_ secret: String, for key: CredentialKey) throws {
        secrets.withLock { $0[key] = secret }
    }

    func get(_ key: CredentialKey) throws -> String? {
        secrets.withLock { $0[key] }
    }

    func delete(_ key: CredentialKey) throws {
        secrets.withLock { $0[key] = nil }
    }

    func pairing() throws -> SensorPairing? {
        try get(.sensorPairing).map { try JSONDecoder().decode(SensorPairing.self, from: Data($0.utf8)) }
    }
}
