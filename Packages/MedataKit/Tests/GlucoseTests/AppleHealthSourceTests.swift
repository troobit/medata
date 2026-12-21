import Foundation
import GRDB
import Platform
import Synchronization
import Testing
import WidgetShared
@testable import Glucose

/// The Apple Health source against a fake `HealthStore` (glucose 1.1, 1.2, 3.2–3.4, 4.1–4.6, 7.3).
final class AppleHealthSourceTests {
    private let database: GlucoseDatabase
    private let suite = "AppleHealthSourceTests-\(UUID())"
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let health = FakeHealthStore()

    init() throws {
        database = try GlucoseDatabase()
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func source() -> AppleHealthSource {
        AppleHealthSource(ingestor: database.ingestor, health: health, defaults: defaults, log: database.lines.log) { base }
    }

    private func connected() async -> AppleHealthSource {
        let source = source()
        await source.connect()
        return source
    }

    private func sample(_ mmol: Double, at time: Date, writer: String = "com.example.meter", name: String = "Meter") -> HealthSample {
        HealthSample(id: UUID(), start: time, mmol: mmol, writerBundleID: writer, writerName: name)
    }

    /// Makes every insert of a reading fail until `allowInserts`.
    private func refuseInserts() throws {
        try database.write { try $0.execute(sql: "CREATE TRIGGER refuse BEFORE INSERT ON reading BEGIN SELECT RAISE(ABORT, 'refused'); END") }
    }

    private func allowInserts() throws {
        try database.write { try $0.execute(sql: "DROP TRIGGER refuse") }
    }

    // MARK: Connecting and the first read (4.1)

    @Test func everySourceIsNotConnectedAtFirst() async {
        #expect(await source().status == SourceStatus(state: .notConnected))
    }

    @Test func connectRequestsReadAccessAndSharesNothing() async {
        _ = await connected()

        // The seam has one authorisation call, and it is for reading.
        #expect(health.authorisations == 1)
        #expect(SourceStatusStore(.appleHealth, defaults: defaults).connected)
    }

    @Test func theFirstReadAsksForThePrevious90DaysWithNoAnchor() async {
        _ = await connected()

        #expect(health.reads.count == 1)
        #expect(health.reads.first?.anchor == nil)
        #expect(health.reads.first?.since == base - 90 * 24 * 3600)
    }

    @Test func theFirstReadStoresTheSamplesOfThePrevious90Days() async throws {
        health.add(sample(5.0, at: base - 91 * 24 * 3600))
        health.add(sample(6.0, at: base - 89 * 24 * 3600))
        health.add(sample(7.0, at: base - 60))

        _ = await connected()

        #expect(try database.readings().map(\.value) == [6.0, 7.0])
        #expect(try database.readings().map(\.mark) == ["appleHealth", "appleHealth"])
    }

    @Test func laterReadsUseTheStoredAnchorAndNoDatePredicate() async throws {
        health.add(sample(6.0, at: base - 600))
        let source = await connected()
        health.add(sample(6.5, at: base - 300))

        await source.start()

        #expect(health.reads.count == 2)
        #expect(health.reads.last?.anchor == FakeHealthStore.anchor(1))
        #expect(health.reads.last?.since == nil)
        #expect(try database.readings().map(\.value) == [6.0, 6.5])
        #expect(try database.state().healthAnchor == FakeHealthStore.anchor(2))
    }

    @Test func aSampleIsDeliveredOncePerAnchor() async throws {
        health.add(sample(6.0, at: base - 600))
        let source = await connected()
        let seq = try #require(try database.readings().first?.seq)
        try database.delete([seq])

        // A deleted reading does not come back: its sample is before the anchor (7.3).
        await source.start()

        #expect(try database.readings().isEmpty)
    }

    @Test func aFailedAuthorisationLeavesTheSourceNotConnectedAndNotWorking() async {
        health.failAuthorisation = true

        let source = await connected()

        #expect(await source.status.state == .notWorking(.healthUnavailable))
        #expect(!SourceStatusStore(.appleHealth, defaults: defaults).connected)
        #expect(health.reads.isEmpty)
    }

    // MARK: The anchor moves only with the readings (4.2)

    @Test func anIngestThatThrowsLeavesTheOldAnchorAndDeliversTheSameSamplesAgain() async throws {
        health.add(sample(6.0, at: base - 600))
        let source = await connected()
        health.add(sample(6.5, at: base - 300))
        health.add(sample(7.0, at: base - 240))
        try refuseInserts()

        await source.start()

        #expect(try database.state().healthAnchor == FakeHealthStore.anchor(1))
        #expect(await source.status.state == .notWorking(.unrecognised))
        #expect(try database.readings().count == 1)

        try allowInserts()
        await source.start()

        #expect(health.reads.suffix(2).map(\.anchor) == [FakeHealthStore.anchor(1), FakeHealthStore.anchor(1)])
        #expect(try database.readings().map(\.value) == [6.0, 6.5, 7.0])
        #expect(try database.state().healthAnchor == FakeHealthStore.anchor(3))
        #expect(await source.status.state == .working)
    }

    @Test func aSampleThatCannotBeAReadingStoresNothingFromTheRead() async throws {
        let source = await connected()
        health.add(sample(6.5, at: base - 300))
        health.add(sample(-1, at: base - 240))

        await source.start()

        #expect(try database.readings().isEmpty)
        #expect(try database.state().healthAnchor == FakeHealthStore.anchor(0))
        #expect(await source.status.state == .notWorking(.unrecognised))
    }

    // MARK: Locked phone (4.3)

    @Test func anInaccessibleDatabaseLeavesTheAnchorAndTheStateAndNoSampleIsSkipped() async throws {
        health.add(sample(6.0, at: base - 600))
        let source = await connected()
        let before = await source.status
        health.add(sample(6.5, at: base - 300))
        health.failure = HealthStoreError.inaccessible

        await source.start()

        #expect(await source.status == before)
        #expect(try database.state().healthAnchor == FakeHealthStore.anchor(1))
        #expect(try database.readings().count == 1)

        // Unlocked: the read runs again on the protected-data signal.
        health.failure = nil
        health.add(sample(7.0, at: base - 240))
        await source.protectedDataBecameAvailable()

        #expect(try database.readings().map(\.value) == [6.0, 6.5, 7.0])
    }

    @Test func aReadThatWasInaccessibleRunsAgainAtAppOpen() async throws {
        let source = await connected()
        health.add(sample(6.5, at: base - 300))
        health.failure = HealthStoreError.inaccessible
        await source.start()
        health.failure = nil

        await source.start()

        #expect(try database.readings().map(\.value) == [6.5])
    }

    // MARK: What is logged (task 19)

    @Test func eachStoredReadIsALineWithItsTriggerAndItsCounts() async throws {
        health.add(sample(6.0, at: base - 600))
        health.add(sample(6.2, at: base - 540))
        let source = await connected()
        health.add(sample(6.5, at: base - 300))
        await source.protectedDataBecameAvailable()
        health.add(sample(6.8, at: base - 240))
        health.update {}
        try await eventually { self.database.lines.info("health_read").count == 3 }

        #expect(database.lines.info("health_read") == [
            "event=health_read code=app_open count=2 count=2", "event=health_read code=protected_data count=1 count=1",
            "event=health_read code=observer count=1 count=1",
        ])
        database.lines.expectFieldsOnly()
    }

    @Test func aReadThatIsNotStoredIsNotLoggedAsARead() async throws {
        let source = await connected()
        health.add(sample(6.5, at: base - 300))
        health.failure = HealthStoreError.inaccessible

        await source.start()

        #expect(database.lines.info("health_read") == ["event=health_read code=app_open count=0 count=0"])
    }

    @Test func anInaccessibleFirstReadStaysAFirstRead() async throws {
        health.add(sample(6.0, at: base - 600))
        health.failure = HealthStoreError.inaccessible
        let source = await connected()
        #expect(await source.status.state == .noReadingsReceived)
        health.failure = nil

        await source.protectedDataBecameAvailable()

        #expect(health.reads.last?.anchor == nil)
        #expect(health.reads.last?.since == base - 90 * 24 * 3600)
        #expect(try database.readings().count == 1)
    }

    // MARK: Observer and background delivery (4.2)

    @Test func startEnablesBackgroundDeliveryAndRunsOneObserverQuery() async {
        let source = await connected()
        await source.start()

        #expect(health.backgroundDelivery == [true])
        #expect(health.observers == 1)
    }

    @Test func twoStartsAtOnceRunOneObserverQuery() async {
        let source = source()
        SourceStatusStore(.appleHealth, defaults: defaults).connected = true

        async let first: Void = source.start()
        async let second: Void = source.start()
        _ = await (first, second)

        #expect(health.observers == 1)
    }

    @Test func theObserversUpdateReadsAndItsCompletionHandlerIsCalledAfterIngestReturns() async throws {
        _ = await connected()
        health.add(sample(6.5, at: base - 300))
        let completed = Mutex<Int?>(nil)

        // When the handler is called, the reading is already stored.
        let storage = database.storage
        health.update {
            let stored = try? storage.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM reading") }
            completed.withLock { $0 = stored ?? nil }
        }

        try await eventually { completed.withLock { $0 } != nil }
        #expect(completed.withLock { $0 } == 1)
    }

    @Test func theCompletionHandlerIsCalledAfterIngestThrows() async throws {
        let source = await connected()
        health.add(sample(6.5, at: base - 300))
        try refuseInserts()
        let completed = Mutex(false)

        health.update { completed.withLock { $0 = true } }

        try await eventually { completed.withLock { $0 } }
        #expect(await source.status.state == .notWorking(.unrecognised))
    }

    @Test func theCompletionHandlerIsCalledWhenTheDatabaseIsInaccessible() async throws {
        _ = await connected()
        health.failure = HealthStoreError.inaccessible
        let completed = Mutex(false)

        health.update { completed.withLock { $0 = true } }

        try await eventually { completed.withLock { $0 } }
    }

    // MARK: Sample to reading, and writers (1.1, 1.2, 4.5)

    @Test func aSamplesTimeIsItsStartDateAndItsValueIsRoundedToOneDecimalPlace() async throws {
        health.add(sample(5.5499, at: base - 300.5))
        health.add(sample(5.55, at: base - 120))

        _ = await connected()

        let readings = try database.readings()
        #expect(readings.map(\.value) == [5.5, 5.6])
        #expect(readings.first?.time == base - 300.5)
    }

    @Test func aWriterFirstSeenIsAddedAsCgmUnderItsName() async throws {
        health.add(sample(6.0, at: base - 600, writer: "com.example.cgm", name: "Sensor app"))
        health.add(sample(6.1, at: base - 300, writer: "com.example.meter", name: "Meter"))

        _ = await connected()

        #expect(try database.ingestor.healthWriters() == [
            HealthWriter(bundleID: "com.example.meter", name: "Meter", provenance: .cgm),
            HealthWriter(bundleID: "com.example.cgm", name: "Sensor app", provenance: .cgm),
        ])
        #expect(try database.readings().map(\.kind) == ["cgm", "cgm"])
    }

    @Test func aWriterSetToBglAppliesToSamplesReadAfterwardsAndLeavesStoredReadings() async throws {
        health.add(sample(6.0, at: base - 600))
        let source = await connected()

        try database.ingestor.setProvenance(.bgl, ofHealthWriter: "com.example.meter")
        health.add(sample(6.4, at: base - 300))
        health.add(sample(6.6, at: base - 240, writer: "com.example.cgm", name: "Sensor app"))
        await source.start()

        #expect(try database.readings().map(\.kind) == ["cgm", "bgl", "cgm"])
        #expect(try database.ingestor.healthWriters().first { $0.bundleID == "com.example.meter" }?.provenance == .bgl)
    }

    @Test func theDeletedObjectsOfAnAnchoredQueryAreIgnored() async throws {
        health.add(sample(6.0, at: base - 600))
        let source = await connected()

        // The seam's read carries added samples and an anchor only; a deletion in Apple Health moves the anchor and nothing else.
        health.delete()
        await source.start()

        #expect(try database.readings().count == 1)
        #expect(try database.state().healthAnchor == FakeHealthStore.anchor(2))
    }

    // MARK: State (3.2, 4.4)

    @Test func theStateIsNoReadingsReceivedUntilASampleHasEverBeenDelivered() async throws {
        let source = await connected()
        #expect(await source.status == SourceStatus(state: .noReadingsReceived))

        health.add(sample(6.0, at: base - 600))
        await source.start()

        #expect(await source.status == SourceStatus(state: .working, lastReadingAt: base - 600))

        // A read that brings nothing leaves it working.
        await source.start()
        #expect(await source.status.state == .working)
    }

    @Test func aSampleAlreadyStoredCountsAsDelivered() async throws {
        try database.ingest(.libreLinkUp, [cgm(6.0, at: base - 600)])
        health.add(sample(6.0, at: base - 600))

        let source = await connected()

        #expect(try database.readings().count == 1)
        #expect(await source.status.state == .working)
    }

    @Test func aQueryFailingForAnotherReasonGivesHealthUnavailable() async throws {
        let source = await connected()
        health.failure = CocoaError(.featureUnsupported)

        await source.start()
        #expect(await source.status.state == .notWorking(.healthUnavailable))

        health.failure = nil
        health.add(sample(6.0, at: base - 600))
        await source.start()
        #expect(await source.status.state == .working)
    }

    @Test func theStatusIsKeptForTheNextLaunchAndPublished() async throws {
        health.add(sample(6.0, at: base - 600))
        let source = await connected()
        let expected = SourceStatus(state: .working, lastReadingAt: base - 600)

        #expect(SourceStatusStore(.appleHealth, defaults: defaults).status == expected)
        var statuses = source.statuses.makeAsyncIterator()
        #expect(await statuses.next() == expected)
        #expect(await self.source().status == expected)
    }

    @Test func startDoesNothingWhileNotConnected() async {
        await source().start()

        #expect(health.reads.isEmpty)
        #expect(health.observers == 0)
        #expect(health.backgroundDelivery.isEmpty)
    }

    // MARK: Disconnect and reconnect (3.4, 4.6)

    @Test func disconnectStopsTheQueriesAndBackgroundDeliveryAndClearsTheFlagAndTheAnchor() async throws {
        health.add(sample(6.0, at: base - 600))
        let source = await connected()

        await source.disconnect()

        try await eventually { self.health.observersStopped == 1 }
        #expect(health.backgroundDelivery == [true, false])
        #expect(!SourceStatusStore(.appleHealth, defaults: defaults).connected)
        #expect(try database.state().healthAnchor == nil)
        #expect(await source.status == SourceStatus(state: .notConnected))
        // Writers and readings stay.
        #expect(try database.ingestor.healthWriters().count == 1)
        #expect(try database.readings().count == 1)
    }

    @Test func nothingIsReadAfterDisconnect() async throws {
        let source = await connected()
        await source.disconnect()
        health.add(sample(6.0, at: base - 600))

        await source.start()
        await source.protectedDataBecameAvailable()

        #expect(health.reads.count == 1)
        #expect(try database.readings().isEmpty)
    }

    @Test func reconnectReadsThePrevious90DaysAgain() async throws {
        health.add(sample(6.0, at: base - 600))
        let source = await connected()
        let seq = try #require(try database.readings().first?.seq)
        try database.delete([seq])
        await source.disconnect()

        await source.connect()

        #expect(health.reads.last?.anchor == nil)
        #expect(health.reads.last?.since == base - 90 * 24 * 3600)
        // The reading deleted before is read again (7.3).
        #expect(try database.readings().map(\.value) == [6.0])
        #expect(health.authorisations == 2)
    }

    @Test func stopEndsTheObserverAndKeepsTheConnection() async throws {
        let source = await connected()

        await source.stop()

        try await eventually { self.health.observersStopped == 1 }
        #expect(SourceStatusStore(.appleHealth, defaults: defaults).connected)
        await source.start()
        #expect(health.observers == 2)
    }
}

// MARK: - Fake

/// Apple Health as a list of samples in the order they were added. An anchor is how many of the
/// list a read has passed.
final class FakeHealthStore: HealthStore {
    struct Read: Equatable {
        let anchor: Data?
        let since: Date?
    }

    private struct State {
        /// Nil is an object deleted from Apple Health, which a read passes without delivering.
        var samples: [HealthSample?] = []
        var reads: [Read] = []
        var authorisations = 0
        var backgroundDelivery: [Bool] = []
        var observers: [AsyncStream<HealthUpdate>.Continuation] = []
        var observersStopped = 0
        var failure: (any Error & Sendable)?
        var failAuthorisation = false
    }

    private let state = Mutex(State())

    var reads: [Read] { state.withLock { $0.reads } }
    var authorisations: Int { state.withLock { $0.authorisations } }
    var backgroundDelivery: [Bool] { state.withLock { $0.backgroundDelivery } }
    var observers: Int { state.withLock { $0.observers.count } }
    var observersStopped: Int { state.withLock { $0.observersStopped } }

    /// What every anchored query throws, while set.
    var failure: (any Error & Sendable)? {
        get { state.withLock { $0.failure } }
        set { state.withLock { $0.failure = newValue } }
    }

    var failAuthorisation: Bool {
        get { state.withLock { $0.failAuthorisation } }
        set { state.withLock { $0.failAuthorisation = newValue } }
    }

    static func anchor(_ count: Int) -> Data {
        Data(String(count).utf8)
    }

    func add(_ sample: HealthSample) {
        state.withLock { $0.samples.append(sample) }
    }

    func delete() {
        state.withLock { $0.samples.append(nil) }
    }

    /// The observer query's update handler fires; `completed` is its completion handler.
    func update(completed: @escaping @Sendable () -> Void) {
        _ = state.withLock { $0.observers.last }?.yield(HealthUpdate(completed: completed))
    }

    func requestReadAuthorisation() async throws {
        try state.withLock {
            $0.authorisations += 1
            if $0.failAuthorisation { throw CocoaError(.featureUnsupported) }
        }
    }

    func setBackgroundDelivery(_ enabled: Bool) async throws {
        state.withLock { $0.backgroundDelivery.append(enabled) }
    }

    func observe() -> AsyncStream<HealthUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(of: HealthUpdate.self)
        continuation.onTermination = { [weak self] _ in self?.state.withLock { $0.observersStopped += 1 } }
        state.withLock { $0.observers.append(continuation) }
        return stream
    }

    func read(anchor: Data?, since: Date?) async throws -> HealthRead {
        try state.withLock { state in
            state.reads.append(Read(anchor: anchor, since: since))
            if let failure = state.failure { throw failure }
            let passed = anchor.flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 0
            let added = state.samples.dropFirst(passed).compactMap(\.self).filter { since == nil || $0.start >= since! }
            return HealthRead(samples: added, anchor: Self.anchor(state.samples.count))
        }
    }
}
