import Foundation
import LibreLinkUp
import Platform
import Testing
import WidgetShared
@testable import Glucose

/// Source selection over the three real sources, each on the fake its own tests use: which source
/// reads, what changing the `cgm` connection does, and that one source's failure stays its own
/// (glucose 3.1, 3.5, 5.3, 5.8, 6.4, 7.2).
@MainActor
final class GlucoseSourcesTests {
    private let database: GlucoseDatabase
    private let suite = "GlucoseSourcesTests-\(UUID())"
    private let defaults: UserDefaults
    private let container: URL
    private let health = FakeHealthStore()
    private let link = FakeLink()
    private let decoder = FakeDecoder()
    private let transport = StubTransport()
    private let credentials = MemoryCredentials()
    private let scheduler = FakeScheduler()
    private let sleeper = Sleeper()
    private let clock = TestClock()
    private let peripheral = UUID()

    init() throws {
        database = try GlucoseDatabase()
        defaults = try #require(UserDefaults(suiteName: suite))
        container = database.directory.appending(path: "group/glucose", directoryHint: .isDirectory)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// What `MedataApp.init` makes, over the fakes.
    private func sources() -> GlucoseSources {
        // `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
        nonisolated(unsafe) let defaults = defaults
        let service = GlucoseService(storage: database.storage, eventLog: database.log, defaults: defaults, container: container) {}
        return GlucoseSources(
            appleHealth: AppleHealthSource(ingestor: database.ingestor, health: health, defaults: defaults) { base },
            libreLinkUp: LibreLinkUpSource(
                ingestor: database.ingestor, client: LibreLinkUpClient(transport: transport), container: container, credentials: credentials,
                scheduler: scheduler, defaults: defaults, now: { [clock] in clock.now }, sleep: { [sleeper] in try await sleeper.sleep($0) }
            ),
            sensor: SensorSource(ingestor: database.ingestor, link: link, decoder: decoder, credentials: credentials, defaults: defaults) { base },
            ingestor: database.ingestor, service: service, defaults: defaults
        )
    }

    // MARK: What an earlier run of the app left

    private func appleHealthIsConnected() {
        SourceStatusStore(.appleHealth, defaults: defaults).connected = true
    }

    private func libreLinkUpIsConnected() throws {
        try credentials.set("a@example.com", for: .libreLinkUpEmail)
        try credentials.set("secret", for: .libreLinkUpPassword)
        let session = LibreLinkUpSession(
            token: "jwt-token", expires: base + 86400, host: LibreLinkUpClient.firstHost, accountID: "account", patientID: "patient-1"
        )
        try session.save(to: credentials)
        SourceStatusStore(.libreLinkUp, defaults: defaults).connected = true
    }

    private func sensorIsPaired() {
        defaults.set(peripheral.uuidString, forKey: SensorSource.peripheralKey)
    }

    private func everySourceIsSetUp(selected: CgmConnection) throws {
        appleHealthIsConnected()
        try libreLinkUpIsConnected()
        sensorIsPaired()
        GlucoseSettings(cgmConnection: selected).save(to: defaults)
    }

    // MARK: What the tests look at

    private var graphRequests: Int {
        transport.requests.count { $0.url?.path().hasSuffix("/graph") == true }
    }

    private var storedSelection: CgmConnection {
        GlucoseSettings(defaults: defaults).cgmConnection
    }

    private func state(_ id: SourceID, of sources: GlucoseSources) -> SourceState? {
        sources.status[id]?.state
    }

    private func sample(_ mmol: Double, at time: Date) -> HealthSample {
        HealthSample(id: UUID(), start: time, mmol: mmol, writerBundleID: "com.example.meter", writerName: "Meter")
    }

    /// `eventually` on the main actor, for conditions that read the sources' observable state.
    private func eventually(_ condition: () async throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<500 {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("the condition never held", sourceLocation: sourceLocation)
    }

    // MARK: At launch (3.1)

    @Test func everySourceIsNotConnectedAtFirstUse() async throws {
        let sources = sources()

        await sources.start()

        try await eventually { self.state(.sensor, of: sources) == .sensor(.notPaired) }
        #expect(state(.appleHealth, of: sources) == .notConnected)
        #expect(state(.libreLinkUp, of: sources) == .notConnected)
        try await settle()
        #expect(health.reads.isEmpty)
        #expect(transport.requests.isEmpty)
        #expect(link.connects.isEmpty)
    }

    @Test func atLaunchLibreLinkUpReadsAndTheSensorDoesNotWhenLibreLinkUpIsSelected() async throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        transport.queue(Recorded.graph)
        let sources = sources()

        await sources.start()

        try await eventually { try self.database.readings().count == 3 }
        try await eventually { self.state(.sensor, of: sources) == .sensor(.notSelected) }
        try await eventually { self.state(.libreLinkUp, of: sources) == .working }
        #expect(health.reads.count == 1)
        try await settle()
        #expect(link.connects.isEmpty)
    }

    @Test func atLaunchTheSensorReadsAndLibreLinkUpDoesNotWhenTheSensorIsSelected() async throws {
        try everySourceIsSetUp(selected: .sensor)
        let sources = sources()

        await sources.start()

        try await eventually { self.link.connects == [self.peripheral] }
        try await eventually { self.state(.libreLinkUp, of: sources) == .notSelected }
        #expect(health.reads.count == 1)
        try await settle()
        #expect(transport.requests.isEmpty)
        #expect(scheduler.requests.isEmpty)
    }

    @Test func appleHealthReadsOnlyWhenItIsConnected() async throws {
        try libreLinkUpIsConnected()
        sensorIsPaired()
        let sources = sources()

        await sources.start()

        try await eventually { self.graphRequests == 1 }
        #expect(health.reads.isEmpty)
        #expect(health.observers == 0)
        #expect(state(.appleHealth, of: sources) == .notConnected)
    }

    @Test func theLastStatusOfTheRunBeforeShowsAtOnce() throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        let last = SourceStatus(state: .working, lastReadingAt: base - 600, lastSuccessAt: base - 300)
        SourceStatusStore(.libreLinkUp, defaults: defaults).status = last

        let sources = sources()

        #expect(sources.status[.libreLinkUp] == last)
        #expect(sources.cgmConnection == .libreLinkUp)
    }

    // MARK: Changing the `cgm` connection (5.8, 7.2)

    @Test func selectingTheSensorStopsLibreLinkUpAndStartsTheSensor() async throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        transport.queue(Recorded.graph)
        let sources = sources()
        await sources.start()
        try await eventually { self.sleeper.sleeps.count == 1 }
        // The fetch at launch spent whatever exemption there was.
        #expect(try !database.state().exemptNextDelivery)

        await sources.select(.sensor)

        #expect(sources.cgmConnection == .sensor)
        #expect(storedSelection == .sensor)
        #expect(try database.state().exemptNextDelivery)
        try await eventually { self.link.connects == [self.peripheral] }
        // The schedule's sleep was cancelled and the background task withdrawn: nothing more is asked for.
        try await eventually { self.sleeper.cancelled == 1 }
        #expect(scheduler.cancels >= 1)
        clock.advance(600)
        try await settle()
        #expect(graphRequests == 1)
        try await eventually { self.state(.libreLinkUp, of: sources) == .notSelected }
    }

    @Test func libreLinkUpKeepsItsCredentialsWhileNotSelected() async throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        let sources = sources()
        await sources.start()

        await sources.select(.sensor)

        #expect(try credentials.get(.libreLinkUpEmail) == "a@example.com")
        #expect(try credentials.get(.libreLinkUpPassword) == "secret")
        #expect(try LibreLinkUpSession.read(from: credentials) != nil)
        #expect(SourceStatusStore(.libreLinkUp, defaults: defaults).connected)
    }

    @Test func selectingLibreLinkUpStopsTheSensorAndStartsLibreLinkUp() async throws {
        try everySourceIsSetUp(selected: .sensor)
        try credentials.set("{\"content\":\"\"}", for: .sensorPairing)
        transport.queue(Recorded.graph)
        let sources = sources()
        await sources.start()
        try await eventually { self.link.connects.count == 1 }

        await sources.select(.libreLinkUp)

        #expect(sources.cgmConnection == .libreLinkUp)
        #expect(storedSelection == .libreLinkUp)
        try await eventually { self.link.dropped == 1 }
        // The exemption was set, and the first fetch after the change used it.
        try await eventually { try self.database.readings().count == 3 }
        try await eventually { self.state(.sensor, of: sources) == .sensor(.notSelected) }
        try await eventually { self.state(.libreLinkUp, of: sources) == .working }
        // The pairing stays.
        #expect(defaults.string(forKey: SensorSource.peripheralKey) == peripheral.uuidString)
        #expect(try credentials.get(.sensorPairing) != nil)
        #expect(link.connects.count == 1)
    }

    /// Selected again inside the request interval, LibreLinkUp cannot fetch yet; it still stops
    /// saying `Not selected` at once (5.8).
    @Test func libreLinkUpSelectedAgainWithTheGateClosedIsNoLongerNotSelected() async throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        transport.queue(Recorded.graph)
        let sources = sources()
        await sources.start()
        try await eventually { self.state(.libreLinkUp, of: sources) == .working }
        await sources.select(.sensor)
        try await eventually { self.state(.libreLinkUp, of: sources) == .notSelected }

        await sources.select(.libreLinkUp)

        try await eventually { self.state(.libreLinkUp, of: sources) == .working }
        #expect(graphRequests == 1)
    }

    @Test func theFirstDeliveryAfterAChangeIsExempt() async throws {
        try everySourceIsSetUp(selected: .sensor)
        // The deletion is later than everything LibreLinkUp will return.
        try database.ingest(.sensor, [cgm(6.0, at: Recorded.latest + 3600), cgm(6.1, at: Recorded.latest + 7200)])
        try database.delete([try database.readings()[1].seq])
        transport.queue(Recorded.graph)
        let sources = sources()
        await sources.start()

        await sources.select(.libreLinkUp)

        try await eventually { try self.database.readings().count == 4 }
        #expect(try !database.state().exemptNextDelivery)
    }

    /// Glucose settings lists the writers and sets each one's provenance through here (4.5).
    @Test func aWritersProvenanceIsListedAndSet() throws {
        let sources = sources()
        #expect(sources.healthWriters().isEmpty)
        _ = try database.ingestor.ingest(Delivery(source: .appleHealth, readings: [], healthWriters: [
            HealthWriter(bundleID: "b.meter", name: "Meter", provenance: .cgm),
            HealthWriter(bundleID: "a.sensor", name: "Sensor app", provenance: .cgm),
        ]))
        #expect(sources.healthWriters().map(\.name) == ["Meter", "Sensor app"])

        sources.setProvenance(.bgl, ofHealthWriter: "b.meter")

        #expect(sources.healthWriters() == [
            HealthWriter(bundleID: "b.meter", name: "Meter", provenance: .bgl),
            HealthWriter(bundleID: "a.sensor", name: "Sensor app", provenance: .cgm),
        ])
    }

    @Test func selectingAConnectionThatIsNotSetUpStartsNothing() async throws {
        try libreLinkUpIsConnected()
        let sources = sources()
        await sources.start()

        await sources.select(.sensor)

        #expect(sources.cgmConnection == .sensor)
        #expect(storedSelection == .sensor)
        try await eventually { self.state(.sensor, of: sources) == .sensor(.notPaired) }
        try await eventually { self.state(.libreLinkUp, of: sources) == .notSelected }
        #expect(link.connects.isEmpty)
    }

    @Test func selectingTheSelectedConnectionChangesNothing() async throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        transport.queue(Recorded.graph)
        let sources = sources()
        await sources.start()
        try await eventually { self.sleeper.sleeps.count == 1 }

        await sources.select(.libreLinkUp)

        #expect(try !database.state().exemptNextDelivery)
        #expect(sleeper.cancelled == 0)
        #expect(link.connects.isEmpty)
    }

    @Test func theSnapshotSaysWhetherLibreLinkUpIsSelected() async throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        let sources = sources()
        #expect(try #require(GlucoseSnapshot.read(from: container)).libreLinkUpSelected)

        await sources.select(.sensor)
        #expect(try #require(GlucoseSnapshot.read(from: container)).libreLinkUpSelected == false)

        await sources.select(.libreLinkUp)
        #expect(try #require(GlucoseSnapshot.read(from: container)).libreLinkUpSelected)
    }

    // MARK: No failure changes the selection (5.8)

    @Test func libreLinkUpRejectingTheSignInLeavesItSelected() async throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        transport.queue("", status: 401)
        transport.queue(Recorded.rejected)
        let sources = sources()

        await sources.start()

        try await eventually { self.state(.libreLinkUp, of: sources) == .notWorking(.signInRejected) }
        try await settle()
        #expect(sources.cgmConnection == .libreLinkUp)
        #expect(storedSelection == .libreLinkUp)
        #expect(link.connects.isEmpty)
        #expect(state(.sensor, of: sources) == .sensor(.notSelected))
    }

    @Test func aSensorThatCannotBeReadLeavesItSelected() async throws {
        try everySourceIsSetUp(selected: .sensor)
        let sources = sources()
        await sources.start()
        try await eventually { self.link.connects.count == 1 }
        link.send(.connected(FakeChannel()))
        try await eventually { self.decoder.sessions.count == 1 }

        decoder.fail(SensorReadFailure.unrecognised)

        try await eventually { self.state(.sensor, of: sources) == .sensor(.cannotRead(.unrecognised)) }
        try await settle()
        #expect(sources.cgmConnection == .sensor)
        #expect(storedSelection == .sensor)
        #expect(transport.requests.isEmpty)
        #expect(state(.libreLinkUp, of: sources) == .notSelected)
    }

    @Test func anEndedSensorLeavesItSelected() async throws {
        try everySourceIsSetUp(selected: .sensor)
        let sources = sources()
        await sources.start()
        try await eventually { self.link.connects.count == 1 }
        link.send(.connected(FakeChannel()))
        try await eventually { self.decoder.sessions.count == 1 }

        decoder.send(.ended)

        try await eventually { self.state(.sensor, of: sources) == .sensor(.ended) }
        #expect(sources.cgmConnection == .sensor)
        #expect(transport.requests.isEmpty)
    }

    // MARK: One source's failure is its own (3.5)

    @Test func aFailedFetchLeavesAppleHealthAsItWas() async throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        health.add(sample(5.5, at: base - 600))
        // Nothing is queued, so the readings request fails as with no network.
        let sources = sources()

        await sources.start()

        try await eventually { self.state(.libreLinkUp, of: sources) == .notWorking(.unreachable) }
        let working = SourceStatus(state: .working, lastReadingAt: base - 600)
        try await eventually { sources.status[.appleHealth] == working }
        try await eventually { self.state(.sensor, of: sources) == .sensor(.notSelected) }

        // Apple Health goes on delivering.
        health.add(sample(5.8, at: base - 300))
        health.update {}
        try await eventually { try self.database.readings().count == 2 }
        #expect(state(.libreLinkUp, of: sources) == .notWorking(.unreachable))
    }

    @Test func aDeliveryThatCannotBeStoredLeavesTheOtherSourcesAsTheyWere() async throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        health.add(sample(5.5, at: base - 600))
        // A value of nothing fails the ingestor's validation, so `ingest` throws for LibreLinkUp alone.
        transport.queue(Recorded.graph(latest: Recorded.entry("7/10/2026 1:10:00 PM", "0"), history: []))
        let sources = sources()

        await sources.start()

        try await eventually { self.state(.libreLinkUp, of: sources) == .notWorking(.unrecognised) }
        try await eventually { self.state(.appleHealth, of: sources) == .working }
        #expect(try database.readings().count == 1)

        health.add(sample(5.8, at: base - 300))
        health.update {}
        try await eventually { try self.database.readings().count == 2 }
        #expect(state(.appleHealth, of: sources) == .working)
    }

    @Test func appleHealthFailingLeavesLibreLinkUpAsItWas() async throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        health.failure = CocoaError(.featureUnsupported)
        transport.queue(Recorded.graph)
        let sources = sources()

        await sources.start()

        try await eventually { self.state(.appleHealth, of: sources) == .notWorking(.healthUnavailable) }
        try await eventually { try self.database.readings().count == 3 }
        #expect(state(.libreLinkUp, of: sources) == .working)
    }

    @Test func aRequestThatHasNotAnsweredDoesNotDelayAppleHealth() async throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        transport.hold()
        health.add(sample(5.5, at: base - 600))
        let sources = sources()

        await sources.start()

        // Apple Health's reading is stored while LibreLinkUp's request is still out.
        try await eventually { try self.database.readings().count == 1 }
        try await eventually { self.graphRequests == 1 }
        transport.release(Recorded.graph)
        try await eventually { self.sleeper.sleeps.count == 1 }
        #expect(try database.readings().count == 4)

        // The same at an app open: the gate is open, and the request is held again.
        transport.hold()
        clock.advance(RequestGate.interval)
        health.add(sample(5.8, at: base - 300))
        let opened = Task { await sources.sceneBecameActive() }
        try await eventually { try self.database.readings().count == 5 }
        try await eventually { self.graphRequests == 2 }

        transport.release(Recorded.graph)
        await opened.value
    }

    // MARK: Background refresh (5.3)

    /// A launch the system makes for the background task starts the sources as well. Whichever
    /// fetch claims the gate, the task ends only once its readings are stored.
    @Test func theBackgroundRefreshEndsAfterTheLaunchsFetch() async throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        transport.hold()
        let sources = sources()

        sources.launch()
        let background = Task { await sources.refreshInBackground() }
        try await eventually { self.graphRequests == 1 }
        try await settle()
        transport.release(Recorded.graph)
        await background.value

        #expect(try database.readings().count == 3)
        #expect(graphRequests == 1)
    }

    @Test func theBackgroundRefreshReadsNothingWhenTheSensorIsSelected() async throws {
        try everySourceIsSetUp(selected: .sensor)
        let sources = sources()
        sources.launch()

        await sources.refreshInBackground()

        #expect(graphRequests == 0)
    }

    // MARK: App open (5.3, 6.4)

    @Test func anAppOpenReadsAppleHealthFromItsAnchor() async throws {
        try everySourceIsSetUp(selected: .sensor)
        health.add(sample(5.5, at: base - 600))
        let sources = sources()
        await sources.start()
        try await eventually { try self.database.readings().count == 1 }
        health.add(sample(5.8, at: base - 300))

        await sources.sceneBecameActive()

        #expect(try database.readings().count == 2)
        #expect(health.reads.last?.anchor == FakeHealthStore.anchor(1))
        #expect(health.reads.last?.since == nil)
        // One observer query, however often the app is opened.
        #expect(health.observers == 1)
    }

    @Test func anAppOpenStoresWhatTheWidgetsFetchedAndFetchesWhenTheGateIsOpen() async throws {
        try everySourceIsSetUp(selected: .libreLinkUp)
        transport.queue(Recorded.graph)
        let sources = sources()
        await sources.start()
        try await eventually { self.sleeper.sleeps.count == 1 }
        let fetched = GlucosePoint(time: Recorded.latest + 300, mmol: 7.7, provenance: .cgm, seq: nil)
        try WidgetFetchedStore(directory: container).write([fetched], after: Recorded.latest)

        // The gate is closed: what the widgets fetched is stored, and no request is made.
        await sources.sceneBecameActive()

        #expect(try database.readings().count == 4)
        #expect(graphRequests == 1)

        // The gate is open: one request.
        clock.advance(RequestGate.interval)
        transport.queue(Recorded.graph(latest: Recorded.entry("7/10/2026 1:20:00 PM", "112"), history: []))
        await sources.sceneBecameActive()

        #expect(graphRequests == 2)
        #expect(try database.readings().count == 5)
    }

    @Test func anAppOpenConnectsTheSensorOnlyWhenNoConnectionIsBeingFollowed() async throws {
        try everySourceIsSetUp(selected: .sensor)
        let sources = sources()

        await sources.sceneBecameActive()
        try await eventually { self.link.connects.count == 1 }

        // The connection is pending: another app open asks for nothing more.
        await sources.sceneBecameActive()
        try await settle()
        #expect(link.connects.count == 1)
        #expect(link.dropped == 0)
    }

    @Test func anAppOpenLeavesTheConnectionThatIsNotSelectedAlone() async throws {
        try everySourceIsSetUp(selected: .sensor)
        let fetched = GlucosePoint(time: base - 60, mmol: 7.7, provenance: .cgm, seq: nil)
        try WidgetFetchedStore(directory: container).write([fetched], after: nil)
        let sources = sources()
        await sources.start()

        await sources.sceneBecameActive()

        try await settle()
        #expect(transport.requests.isEmpty)
        #expect(try database.readings().isEmpty)

        // And the sensor, when LibreLinkUp is the one selected.
        await sources.select(.libreLinkUp)
        try await eventually { self.link.dropped == 1 }
        await sources.sceneBecameActive()
        try await settle()
        #expect(link.connects.count == 1)
    }
}
