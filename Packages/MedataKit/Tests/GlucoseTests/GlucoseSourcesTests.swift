import Foundation
import LibreLinkUp
import Platform
import Synchronization
import Testing
@testable import Glucose
import WidgetShared

/// `GlucoseSources` over the three sources, each built on the fakes of its own tests: which source
/// reads, the user's `cgm` connection choice, and one source's failure leaving the others alone
/// (glucose 3.1, 3.5, 5.3, 5.8, 6.4, 7.2).
@MainActor
final class GlucoseSourcesTests {
    private let db: GlucoseDatabase
    private let suite = "GlucoseSourcesTests-\(UUID())"
    private let defaults: UserDefaults
    /// `SharedContainer.glucose`: the gate, the widget-fetched file and the snapshot.
    private let directory: URL
    private let health = FakeHealthStore()
    private let server = StubLibreLinkUp()
    private let transport: HeldTransport
    private let credentials = MemoryCredentials()
    private let scheduler = FakeScheduler()
    private let link = FakeLink()
    private let decoder = FakeDecoder()
    private let notifications = NotificationCenter()
    private let paired = FoundSensor(id: UUID(), name: "ABBOTT1A2B3C")
    /// A whole second of the real clock, so reading times survive the database exactly.
    private let now: Date
    /// LibreLinkUp's clock: its foreground task's sleeps end only when a test allows them.
    private let time: ManualTime

    init() throws {
        db = try GlucoseDatabase()
        defaults = try #require(UserDefaults(suiteName: suite))
        directory = db.directory.appending(path: "group/glucose", directoryHint: .isDirectory)
        transport = HeldTransport(server)
        let now = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
        self.now = now
        time = ManualTime(now)
    }

    deinit {
        time.end()
        transport.end()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The sources as `MedataApp.init` makes them, which starts them.
    private func makeSources() -> GlucoseSources {
        // `UserDefaults` is thread-safe but not declared `Sendable`.
        nonisolated(unsafe) let defaults = defaults
        let time = time
        let ingestor = db.ingestor
        let log = db.lines.log
        let service = GlucoseService(storage: db.storage, eventLog: db.log, defaults: defaults, container: directory, log: log) {}
        return GlucoseSources(
            appleHealth: AppleHealthSource(store: health, ingestor: ingestor, defaults: defaults, notifications: notifications, log: log),
            libreLinkUp: LibreLinkUpSource(
                client: LibreLinkUpClient(transport: transport), directory: directory, ingestor: ingestor, scheduler: scheduler,
                credentials: credentials, defaults: defaults, now: { time.now }, sleep: { try await time.sleep(until: $0) }, log: log
            ),
            sensor: SensorSource(link: link, decoder: decoder, ingestor: ingestor, credentials: credentials, defaults: defaults, log: log),
            ingestor: ingestor, service: service
        )
    }

    // MARK: Set up before launch, as a relaunch finds them

    private func connectAppleHealth(_ samples: [HealthSample] = []) {
        SourceDefaults(.appleHealth, defaults: defaults).connected = true
        health.add(samples)
    }

    private func connectLibreLinkUp() throws {
        try credentials.set("a@example.com", for: .libreLinkUpEmail)
        try credentials.set("secret", for: .libreLinkUpPassword)
        let host = try #require(URL(string: "https://api-eu.libreview.io"))
        try LibreLinkUpSession(auth: LibreLinkUpAuth(token: "token-1", expires: nil, host: host, accountID: "account-1"), patientID: "patient-1")
            .save(to: credentials)
        SourceDefaults(.libreLinkUp, defaults: defaults).connected = true
    }

    private func pairSensor() throws {
        defaults.set(paired.id.uuidString, forKey: SensorSource.peripheralKey)
        let pairing = try JSONEncoder().encode(SensorPairing(content: Data([1, 2, 3])))
        try credentials.set(String(decoding: pairing, as: UTF8.self), for: .sensorPairing)
    }

    private func choose(_ connection: CgmConnection) {
        GlucoseSettings(cgmConnection: connection).save(to: defaults)
    }

    /// Shuts the request gate for 5 minutes, as a fetch a moment ago does.
    private func closeGate() {
        #expect(RequestGate(directory: directory).claim(now: now))
    }

    // MARK: Helpers

    private func ago(_ minutes: Double) -> Date {
        now.addingTimeInterval(-minutes * 60)
    }

    private func sample(_ time: Date, _ mmol: Double) -> HealthSample {
        HealthSample(id: UUID(), start: time, mmol: mmol, writerBundleID: "com.example.meter", writerName: "Meter")
    }

    /// A LibreLinkUp graph of one history entry and the latest measurement, 6.0 mmol/L each.
    private func graph(_ history: Date, latest: Date) -> String {
        Server.graph([(history, 108)], latest: (latest, 108))
    }

    /// The source of each stored reading, in the order stored.
    private func marks() throws -> [String] {
        try db.readings().map(\.mark)
    }

    private func count(_ source: SourceID) throws -> Int {
        try marks().filter { $0 == source.rawValue }.count
    }

    private var graphRequests: Int {
        server.paths.filter { $0.hasSuffix("/graph") }.count
    }

    /// Waits until `condition` holds, or records an issue after 5 seconds.
    private func waitFor(_ condition: () throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while try !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("Not met within 5 seconds", sourceLocation: sourceLocation)
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: Launch (3.1)

    @Test func everySourceIsNotConnectedAtFirstUseAndNothingIsRead() async throws {
        let sources = makeSources()
        await sources.sceneBecameActive()

        try await waitFor { sources.status.count == 3 }
        #expect(sources.status[.appleHealth]?.state == .notConnected)
        #expect(sources.status[.libreLinkUp]?.state == .notConnected)
        #expect(sources.status[.sensor]?.state == .sensor(.notPaired))
        #expect(sources.cgmConnection == .libreLinkUp)
        #expect(health.queries.isEmpty)
        #expect(transport.arrived == 0)
        #expect(link.connections.isEmpty)
    }

    @Test func atLaunchLibreLinkUpFetchesWhenSelectedAndTheSensorIsNotStarted() async throws {
        try connectLibreLinkUp()
        try pairSensor()
        server.reply(graph(ago(10), latest: ago(5)))

        let sources = makeSources()
        await sources.launching?.value

        #expect(server.paths == ["/llu/connections/patient-1/graph"])
        #expect(try marks() == ["libreLinkUp", "libreLinkUp"])
        #expect(link.connections.isEmpty)
        try await waitFor { sources.status[.libreLinkUp]?.state == .working }
        try await waitFor { sources.status[.sensor]?.state == .sensor(.notSelected) }
    }

    @Test func atLaunchTheSensorConnectsWhenSelectedAndLibreLinkUpIsNotStarted() async throws {
        try connectLibreLinkUp()
        try pairSensor()
        choose(.sensor)

        let sources = makeSources()
        await sources.launching?.value

        try await waitFor { self.link.connections.count == 1 }
        #expect(link.connections[0].id == paired.id)
        #expect(transport.arrived == 0)
        try await waitFor { sources.status[.libreLinkUp]?.state == .notSelected }
        try await waitFor { sources.status[.sensor]?.state == .sensor(.searching) }
    }

    /// Glucose settings derives the sensor's state again as time passes (6.6), so it needs what
    /// the state is derived from, kept as the sensor sends each status. A connection that leaves
    /// the derived state as it was still reaches it.
    @Test func theSensorsConditionsFollowEachStatusItSends() async throws {
        try pairSensor()
        choose(.sensor)
        let sources = makeSources()
        try await waitFor { self.link.connections.count == 1 }
        try await waitFor { sources.sensorConditions.paired }
        #expect(!sources.sensorConditions.connectedSinceLaunch)

        link.connections[0].events.yield(.bluetooth(.poweredOn))
        try await waitFor { sources.sensorConditions.bluetooth == .poweredOn }
        link.connections[0].events.yield(.connected(FakeChannel()))
        try await waitFor { sources.sensorConditions.connectedSinceLaunch }
    }

    @Test(arguments: [false, true])
    func atLaunchAppleHealthReadsOnlyWhileConnected(_ connected: Bool) async throws {
        if connected {
            connectAppleHealth([sample(ago(5), 6.1)])
        }

        let sources = makeSources()
        await sources.launching?.value

        #expect(health.queries.count == (connected ? 1 : 0))
        #expect(health.observersRunning == (connected ? 1 : 0))
        #expect(try count(.appleHealth) == (connected ? 1 : 0))
    }

    // MARK: Selection (5.8, 7.2)

    @Test func selectingTheSensorStopsLibreLinkUpExemptsConnectsTheSensorAndStoresTheChoice() async throws {
        try connectLibreLinkUp()
        try pairSensor()
        closeGate()
        let sources = makeSources()
        await sources.launching?.value
        try await waitFor { sources.status[.libreLinkUp]?.state == .working }

        await sources.select(.sensor)

        #expect(sources.cgmConnection == .sensor)
        #expect(GlucoseSettings.load(from: defaults).cgmConnection == .sensor)
        #expect(GlucoseSnapshot.read(from: directory)?.libreLinkUpSelected == false)
        #expect(try db.isExempt())
        #expect(scheduler.cancels == 1)
        try await waitFor { self.link.connections.count == 1 }
        try await waitFor { sources.status[.libreLinkUp]?.state == .notSelected }
        #expect(try credentials.get(.libreLinkUpEmail) == "a@example.com")
        #expect(try credentials.get(.libreLinkUpPassword) == "secret")
        #expect(try credentials.get(.libreLinkUpSession) != nil)
        #expect(transport.arrived == 0)
    }

    @Test func selectingLibreLinkUpStopsTheSensorExemptsFetchesAndStoresTheChoice() async throws {
        try connectLibreLinkUp()
        try pairSensor()
        choose(.sensor)
        let sources = makeSources()
        await sources.launching?.value
        // The sensor delivers a reading of a minute ago, so LibreLinkUp's older history is stored
        // only by the exemption.
        try await waitFor { self.link.connections.count == 1 }
        link.connections[0].events.yield(.connected(FakeChannel()))
        try await waitFor { self.decoder.sessions.count == 1 }
        decoder.sessions[0].events.yield(.readings([cgm(ago(1), 6.0)]))
        try await waitFor { try self.db.deliveredThrough() == self.ago(1) }
        server.reply(graph(ago(20), latest: ago(10)))

        await sources.select(.libreLinkUp)

        #expect(sources.cgmConnection == .libreLinkUp)
        #expect(GlucoseSettings.load(from: defaults).cgmConnection == .libreLinkUp)
        #expect(GlucoseSnapshot.read(from: directory)?.libreLinkUpSelected == true)
        #expect(try marks() == ["sensor", "libreLinkUp", "libreLinkUp"])
        #expect(try !db.isExempt())
        try await waitFor { self.link.isTerminated(0) }
        try await waitFor { sources.status[.sensor]?.state == .sensor(.notSelected) }
        try await waitFor { sources.status[.libreLinkUp]?.state == .working }
        #expect(defaults.string(forKey: SensorSource.peripheralKey) == paired.id.uuidString)
        #expect(try credentials.get(.sensorPairing) != nil)
    }

    @Test func choosingTheConnectionAlreadySelectedChangesNothing() async throws {
        try connectLibreLinkUp()
        closeGate()
        let sources = makeSources()
        await sources.launching?.value

        await sources.select(.libreLinkUp)

        #expect(try !db.isExempt())
        #expect(scheduler.cancels == 0)
    }

    @Test(arguments: [CgmConnection.libreLinkUp, .sensor])
    func noFailureOfAnySourceAltersTheCgmConnection(_ connection: CgmConnection) async throws {
        connectAppleHealth()
        health.fail(with: CocoaError(.fileReadUnknown))
        try connectLibreLinkUp()
        try pairSensor()
        choose(connection)
        // LibreLinkUp's readings request forces a sign-in, and signing in again is rejected (5.7).
        server.reply(Reply(status: 401, body: #"{"message":"Unauthorized"}"#))
        server.reply(#"{"status":2,"error":{"message":"notAuthenticated"}}"#)

        let sources = makeSources()
        await sources.launching?.value
        if connection == .sensor {
            // The sensor's session cannot read it (6.7).
            try await waitFor { self.link.connections.count == 1 }
            link.connections[0].events.yield(.connected(FakeChannel()))
            try await waitFor { self.decoder.sessions.count == 1 }
            decoder.sessions[0].events.finish(throwing: SensorReadFailure.unrecognised)
        }

        try await waitFor { sources.status[.appleHealth]?.state == .notWorking(.healthUnavailable) }
        switch connection {
        case .libreLinkUp: try await waitFor { sources.status[.libreLinkUp]?.state == .notWorking(.signInRejected) }
        case .sensor: try await waitFor { sources.status[.sensor]?.state == .sensor(.cannotRead(.unrecognised)) }
        }
        #expect(sources.cgmConnection == connection)
        #expect(GlucoseSettings.load(from: defaults).cgmConnection == connection)
    }

    // MARK: One source's failure (3.5)

    @Test func aSourceWaitingOnTheNetworkDelaysNoOther() async throws {
        connectAppleHealth([sample(ago(5), 6.1)])
        try connectLibreLinkUp()
        transport.hold()
        let sources = makeSources()

        // LibreLinkUp's readings request has no answer yet; Apple Health reads and stores meanwhile.
        try await waitFor { self.transport.arrived == 1 }
        try await waitFor { try self.marks() == ["appleHealth"] }
        try await waitFor { sources.status[.appleHealth]?.state == .working }
        try await waitFor { sources.status[.libreLinkUp]?.state == .working }

        health.add([sample(ago(1), 6.3)])
        await sources.sceneBecameActive()
        #expect(try marks() == ["appleHealth", "appleHealth"])

        server.reply(graph(ago(20), latest: ago(10)))
        transport.release()
        try await waitFor { try self.count(.libreLinkUp) == 2 }
    }

    @Test func anIngestThatThrowsLeavesTheOtherSourcesStatusAsItWas() async throws {
        connectAppleHealth([sample(ago(30), 6.1)])
        try connectLibreLinkUp()
        try pairSensor()
        server.reply(graph(ago(10), latest: ago(5)))
        let sources = makeSources()
        await sources.launching?.value
        try await waitFor { sources.status[.appleHealth]?.state == .working && sources.status[.libreLinkUp]?.state == .working }
        try await waitFor { sources.status[.sensor]?.state == .sensor(.notSelected) }
        let before = sources.status

        // A sample not in a form Medata recognises: nothing from the read is stored (3.3).
        health.add([sample(ago(1), .nan)])
        await sources.sceneBecameActive()

        try await waitFor { sources.status[.appleHealth]?.state == .notWorking(.unrecognised) }
        #expect(sources.status[.libreLinkUp] == before[.libreLinkUp])
        #expect(sources.status[.sensor] == before[.sensor])
        #expect(try marks().count == 3)
    }

    @Test func aFetchThatFailsLeavesTheOtherSourcesReading() async throws {
        connectAppleHealth()
        try connectLibreLinkUp()
        server.reply(graph(ago(10), latest: ago(5)))
        let sources = makeSources()
        await sources.launching?.value
        try await waitFor { sources.status[.libreLinkUp]?.state == .working && sources.status[.appleHealth]?.state == .noReadingsReceived }
        let before = sources.status[.appleHealth]

        // LibreLinkUp's next fetch, 5 minutes on, cannot reach the server.
        server.fail(URLError(.notConnectedToInternet))
        time.allow()
        try await waitFor { sources.status[.libreLinkUp]?.state == .notWorking(.unreachable) }
        #expect(sources.status[.appleHealth] == before)

        health.add([sample(ago(1), 6.3)])
        health.fireObserver {}
        try await waitFor { try self.count(.appleHealth) == 1 }
        try await waitFor { sources.status[.appleHealth]?.state == .working }
    }

    // MARK: Log lines (task 19)

    /// What set each read and fetch going is in its line, so a launch for a background wake or the
    /// background task is not counted as an app open.
    @Test func eachReadAndFetchNamesWhatSetItGoing() async throws {
        connectAppleHealth()
        try connectLibreLinkUp()
        server.reply(graph(ago(30), latest: ago(25)))
        let sources = makeSources()
        await sources.launching?.value

        await sources.sceneBecameActive()
        await sources.refreshInBackground()
        await sources.select(.sensor)
        await sources.select(.libreLinkUp)

        #expect(db.lines.info("health_read") == ["event=health_read code=launch count=0", "event=health_read code=appOpen count=0"])
        #expect(db.lines.info("librelinkup_fetch") == [
            "event=librelinkup_fetch code=launch code=fetched",
            "event=librelinkup_fetch code=appOpen code=refused",
            "event=librelinkup_fetch code=backgroundTask code=refused",
            "event=librelinkup_fetch code=select code=refused",
        ])
        db.lines.expectLogFieldsOnly()
    }

    // MARK: App open and the background refresh (5.3, 6.4)

    @Test func atAppOpenAppleHealthReadsAndLibreLinkUpDrainsTheWidgetFileThenFetches() async throws {
        connectAppleHealth()
        try connectLibreLinkUp()
        try pairSensor()
        server.reply(graph(ago(30), latest: ago(25)))
        let sources = makeSources()
        await sources.launching?.value
        #expect(health.queries.count == 1)
        #expect(try count(.libreLinkUp) == 2)

        // A widget has fetched a reading since, and 5 minutes on the gate is open again.
        try WidgetFetchedStore(directory: directory).write([cgm(ago(20), 6.4)], deliveredThrough: try db.deliveredThrough())
        health.add([sample(ago(15), 6.2)])
        time.advance(by: 300)
        server.reply(graph(ago(25), latest: ago(10)))
        await sources.sceneBecameActive()

        #expect(health.queries.count == 2)
        #expect(graphRequests == 2)
        #expect(try count(.appleHealth) == 1)
        // The drained reading at 20 minutes ago, then the fetch's reading at 10 minutes ago.
        #expect(try db.readings().filter { $0.mark == "libreLinkUp" }.map(\.time).suffix(2) == [ago(20), ago(10)])
        #expect(link.connections.isEmpty)
    }

    @Test func atAppOpenTheSelectedSensorKeepsItsOneConnectionAndLibreLinkUpIsNotAsked() async throws {
        connectAppleHealth()
        try connectLibreLinkUp()
        try pairSensor()
        choose(.sensor)
        let sources = makeSources()
        await sources.launching?.value
        try await waitFor { self.link.connections.count == 1 }

        await sources.sceneBecameActive()
        try await Task.sleep(for: .milliseconds(100))

        #expect(health.queries.count == 2)
        #expect(link.connections.count == 1)
        #expect(!link.isTerminated(0))
        #expect(transport.arrived == 0)
    }

    @Test func theBackgroundRefreshFetchesNothingWhileTheSensorIsSelected() async throws {
        try connectLibreLinkUp()
        try pairSensor()
        choose(.sensor)
        let sources = makeSources()

        await sources.refreshInBackground()

        #expect(transport.arrived == 0)
        try await waitFor { sources.status[.libreLinkUp]?.state == .notSelected }
    }

    @Test func theBackgroundRefreshEndsOnlyOnceTheLaunchsFetchIsStored() async throws {
        try connectLibreLinkUp()
        transport.hold()
        let sources = makeSources()
        try await waitFor { self.transport.arrived == 1 }

        let ended = Recorder<Bool>()
        let refresh = Task {
            await sources.refreshInBackground()
            ended.add(true)
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(ended.values.isEmpty)

        server.reply(graph(ago(10), latest: ago(5)))
        transport.release()
        await refresh.value
        #expect(try count(.libreLinkUp) == 2)
        #expect(graphRequests == 1)
    }
}

/// Passes each request to the stub, except that while held a request waits until released.
final class HeldTransport: LibreLinkUpTransport {
    private struct State {
        var held = false
        var ended = false
        var arrived = 0
    }

    private let state = Mutex(State())
    private let stub: StubLibreLinkUp

    init(_ stub: StubLibreLinkUp) {
        self.stub = stub
    }

    /// The requests sent, held or not.
    var arrived: Int { state.withLock { $0.arrived } }

    func hold() {
        state.withLock { $0.held = true }
    }

    func release() {
        state.withLock { $0.held = false }
    }

    /// Fails every request still held, at the end of a test.
    func end() {
        state.withLock { $0.ended = true }
    }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        state.withLock { $0.arrived += 1 }
        while true {
            let (held, ended) = state.withLock { ($0.held, $0.ended) }
            if ended {
                throw URLError(.cancelled)
            }
            if !held {
                return try await stub.send(request)
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
