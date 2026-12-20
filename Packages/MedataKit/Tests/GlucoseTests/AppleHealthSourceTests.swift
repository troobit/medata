import Foundation
import GRDB
import Platform
import Records
import Synchronization
import Testing
@testable import Glucose
import WidgetShared

/// `AppleHealthSource` against a fake `HealthStore` (glucose 1.1, 1.2, 3.2–3.4, 4.1–4.6, 7.3).
final class AppleHealthSourceTests {
    private let db: GlucoseDatabase
    private let suite = "AppleHealthSourceTests-\(UUID())"
    private let defaults: UserDefaults
    private let store = FakeHealthStore()
    private let notifications = NotificationCenter()
    /// A whole second of the real clock, so sample times survive the database exactly.
    private let now = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))

    init() throws {
        db = try GlucoseDatabase()
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func makeSource() -> AppleHealthSource {
        // `UserDefaults` is thread-safe but not declared `Sendable`.
        nonisolated(unsafe) let defaults = defaults
        return AppleHealthSource(store: store, ingestor: db.ingestor, defaults: defaults, notifications: notifications, log: db.lines.log)
    }

    private func ago(_ minutes: Double) -> Date {
        now.addingTimeInterval(-minutes * 60)
    }

    private func sample(_ time: Date, _ mmol: Double, writer: String = "com.example.meter") -> HealthSample {
        HealthSample(id: UUID(), start: time, mmol: mmol, writerBundleID: writer, writerName: "Meter")
    }

    /// The newest status the source has handed to Glucose settings.
    private func streamed(_ source: AppleHealthSource) async -> SourceStatus? {
        var statuses = source.statuses.makeAsyncIterator()
        return await statuses.next()
    }

    private var connectedFlag: Bool {
        SourceDefaults(.appleHealth, defaults: defaults).connected
    }

    // MARK: Connect and the first read (4.1)

    @Test func connectAsksForReadAccessThenReadsThePrevious90DaysWithNoAnchor() async throws {
        store.add([sample(ago(10), 6.2), sample(ago(5), 6.4)])
        let source = makeSource()

        await source.connect()

        #expect(store.authorisations == 1)
        let query = try #require(store.queries.first)
        #expect(query.anchor == nil)
        let start = try #require(query.start)
        #expect(abs(start.timeIntervalSince(now.addingTimeInterval(-90 * 86_400))) < 5)
        #expect(try db.readings().map(\.value) == [6.2, 6.4])
        #expect(try db.healthAnchor() == store.anchor)
        #expect(connectedFlag)
    }

    @Test func laterReadsUseTheStoredAnchorAndNoDatePredicate() async throws {
        store.add([sample(ago(10), 6.2)])
        let source = makeSource()
        await source.connect()
        let anchor = try db.healthAnchor()

        store.add([sample(ago(1), 6.8)])
        let done = Recorder<Bool>()
        store.fireObserver { done.add(true) }
        try await until { !done.values.isEmpty }

        let query = try #require(store.queries.last)
        #expect(query.anchor == anchor)
        #expect(query.start == nil)
        #expect(try db.readings().map(\.value) == [6.2, 6.8])
    }

    @Test func startEnablesImmediateBackgroundDeliveryAndRunsTheObserver() async throws {
        let source = makeSource()
        await source.connect()

        #expect(store.backgroundDelivery == [true])
        #expect(store.observersRunning == 1)

        // Safe to call again: one observer, and the read runs again (app open, 4.2).
        let reads = store.queries.count
        await source.start()
        #expect(store.observersRunning == 1)
        #expect(store.queries.count == reads + 1)
    }

    @Test func startDoesNothingUntilConnectedAndResumesAfterARelaunch() async throws {
        let source = makeSource()
        await source.start()
        #expect(store.queries.isEmpty)
        #expect(store.observersRunning == 0)
        #expect(await source.status.state == .notConnected)

        await source.connect()
        let relaunched = makeSource()
        await relaunched.start()
        #expect(store.observersRunning == 2)
        #expect(store.queries.count == 2)
    }

    // MARK: Read once (4.2)

    @Test func theAnchorIsStoredOnlyWithTheReadings() async throws {
        store.add([sample(ago(10), 6.2), sample(ago(5), 6.4)])
        try db.refuse("INSERT", on: "reading")
        let source = makeSource()

        await source.connect()
        #expect(try db.readings().isEmpty)
        #expect(try db.healthAnchor() == nil)
        #expect(await source.status.state == .notWorking(.unrecognised))

        // The same samples are delivered at the next read, from no anchor.
        try db.write { try $0.execute(sql: "DROP TRIGGER temp.refuse_insert_reading") }
        await source.start()
        #expect(store.queries.last?.anchor == nil)
        #expect(try db.readings().map(\.value) == [6.2, 6.4])
        #expect(try db.healthAnchor() == store.anchor)
        #expect(await source.status.state == .working)
    }

    @Test func aSampleNotInTheExpectedFormStoresNothingFromItsRead() async throws {
        store.add([sample(ago(10), 6.2), sample(ago(5), .nan)])
        let source = makeSource()

        await source.connect()
        #expect(try db.readings().isEmpty)
        #expect(try db.healthAnchor() == nil)
        #expect(await source.status.state == .notWorking(.unrecognised))
    }

    // MARK: Locked phone (4.3)

    @Test func aLockedPhoneChangesNothingAndTheReadRunsAgainOnUnlock() async throws {
        store.add([sample(ago(10), 6.2)])
        let source = makeSource()
        await source.connect()
        let anchor = try db.healthAnchor()
        let before = await source.status

        store.fail(with: HealthStoreError.databaseInaccessible)
        store.add([sample(ago(3), 6.6)])
        let done = Recorder<Bool>()
        store.fireObserver { done.add(true) }
        try await until { !done.values.isEmpty }
        #expect(try db.healthAnchor() == anchor)
        #expect(try db.readings().count == 1)
        #expect(await source.status == before)

        // Unlocked: protected data becomes available and the read resumes from the same anchor.
        store.fail(with: nil)
        store.add([sample(ago(2), 6.7)])
        let reads = store.queries.count
        notifications.post(name: AppleHealthSource.protectedDataAvailable, object: nil)
        try await until { try self.db.readings().count == 3 }
        #expect(store.queries[reads].anchor == anchor)
        #expect(try db.readings().map(\.value) == [6.2, 6.6, 6.7])
    }

    @Test func aLockedPhoneIsReadAgainAtAppOpen() async throws {
        let source = makeSource()
        await source.connect()
        let anchor = try db.healthAnchor()

        store.fail(with: HealthStoreError.databaseInaccessible)
        store.add([sample(ago(3), 6.6)])
        await source.start()
        #expect(try db.readings().isEmpty)
        #expect(await source.status.state == .noReadingsReceived)

        store.fail(with: nil)
        await source.start()
        #expect(store.queries.last?.anchor == anchor)
        #expect(try db.readings().map(\.value) == [6.6])
    }

    // MARK: Background delivery (4.2)

    @Test func theObserversCompletionIsCalledAfterIngestReturnsAndAfterItThrows() async throws {
        let source = makeSource()
        await source.connect()
        let pool = db.database
        let storedAtCompletion = Recorder<Int>()
        let complete = { @Sendable in
            storedAtCompletion.add((try? pool.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM reading") }) ?? -1)
        }

        store.add([sample(ago(3), 6.6)])
        store.fireObserver(complete)
        try await until { storedAtCompletion.values.count == 1 }
        #expect(storedAtCompletion.values == [1])

        try db.refuse("INSERT", on: "reading")
        store.add([sample(ago(2), 6.7)])
        store.fireObserver(complete)
        try await until { storedAtCompletion.values.count == 2 }
        #expect(storedAtCompletion.values == [1, 1])
        #expect(await source.status.state == .notWorking(.unrecognised))
    }

    // MARK: Log lines (task 19)

    /// The phone checks read the samples stored after unlock and on a background wake from these
    /// lines: each read's trigger and sample count, then the ingest's stored count.
    @Test func eachReadLogsItsTriggerAndSampleCount() async throws {
        store.add([sample(ago(10), 6.2), sample(ago(9), 6.3)])
        let source = makeSource()
        await source.connect()

        store.add([sample(ago(8), 6.4)])
        let done = Recorder<Bool>()
        store.fireObserver { done.add(true) }
        try await until { !done.values.isEmpty }

        store.add([sample(ago(7), 6.5), sample(ago(6), 6.6), sample(ago(5), 6.7)])
        notifications.post(name: AppleHealthSource.protectedDataAvailable, object: nil)
        try await until { try self.db.readings().count == 6 }

        await source.start()
        await source.start(.launch)

        #expect(db.lines.info("health_read") == [
            "event=health_read code=connect count=2",
            "event=health_read code=observer count=1",
            "event=health_read code=protectedData count=3",
            "event=health_read code=appOpen count=0",
            "event=health_read code=launch count=0",
        ])
        #expect(db.lines.info("ingest_stored") == [2, 1, 3, 0, 0].map { "event=ingest_stored code=appleHealth count=\($0)" })
        db.lines.expectLogFieldsOnly()
    }

    @Test func aReadOnALockedPhoneLogsNoSampleCount() async throws {
        let source = makeSource()
        await source.connect()
        store.fail(with: HealthStoreError.databaseInaccessible)

        await source.start()

        #expect(db.lines.info("health_read") == ["event=health_read code=connect count=0"])
        #expect(db.lines.info("health_locked") == ["event=health_locked"])
    }

    // MARK: Sample to reading (1.1, 1.2, 4.5)

    @Test func aSampleIsReadAtItsStartDateInMmolToOneDecimalPlace() async throws {
        store.add([sample(ago(10), 6.04), sample(ago(5), 6.06)])
        let source = makeSource()
        await source.connect()

        let readings = try db.readings()
        #expect(readings.map(\.value) == [6.0, 6.1])
        #expect(readings.map(\.time) == [ago(10), ago(5)])
        #expect(readings.map(\.mark) == ["appleHealth", "appleHealth"])
    }

    @Test func aWriterFirstSeenIsAddedAsCgm() async throws {
        store.add([sample(ago(10), 6.2, writer: "com.example.cgm")])
        let source = makeSource()
        await source.connect()

        #expect(try db.writers() == [HealthWriter(bundleID: "com.example.cgm", name: "Meter", provenance: .cgm)])
        #expect(try db.readings().map(\.kind) == ["cgm"])
    }

    @Test func aWriterSetToBglAppliesToSamplesReadAfterwardsOnly() async throws {
        store.add([sample(ago(10), 6.2)])
        let source = makeSource()
        await source.connect()
        try db.write { try $0.execute(sql: "UPDATE glucose_health_writer SET provenance = 'bgl'") }

        store.add([sample(ago(4), 6.6)])
        await source.start()

        let readings = try db.readings()
        #expect(readings.map(\.kind) == ["cgm", "bgl"])
        #expect(readings.map(\.value) == [6.2, 6.6])
        #expect(try db.writers().map(\.provenance) == [.bgl])
    }

    /// What Glucose settings lists and sets (4.5): setting one writer changes only its row, and
    /// only samples read afterwards; stored readings stay as they are.
    @Test func settingAWritersProvenanceChangesOnlyItsRowAndLaterSamples() async throws {
        store.add([sample(ago(10), 6.2), sample(ago(9), 6.3, writer: "com.example.other")])
        let source = makeSource()
        await source.connect()
        #expect(try await source.writers().map(\.provenance) == [.cgm, .cgm])

        try await source.setProvenance(.bgl, forWriter: "com.example.meter")

        let writers = try await source.writers()
        #expect(Dictionary(uniqueKeysWithValues: writers.map { ($0.bundleID, $0.provenance) }) == [
            "com.example.meter": .bgl, "com.example.other": .cgm,
        ])
        store.add([sample(ago(4), 6.6)])
        await source.start()
        #expect(try db.readings().map(\.kind) == ["cgm", "cgm", "bgl"])
    }

    // MARK: State (3.2, 4.4)

    @Test func theStateIsNoReadingsReceivedUntilASampleArrivesThenWorking() async throws {
        let source = makeSource()
        await source.connect()
        #expect(await source.status == SourceStatus(state: .noReadingsReceived))

        store.add([sample(ago(4), 6.6)])
        await source.start()
        #expect(await source.status == SourceStatus(state: .working, lastReadingAt: ago(4)))
        #expect(await streamed(source) == SourceStatus(state: .working, lastReadingAt: ago(4)))

        // A relaunch shows the last reading time at once.
        let relaunched = makeSource()
        #expect(await relaunched.status == SourceStatus(state: .working, lastReadingAt: ago(4)))
    }

    @Test func aQueryFailingForAnotherReasonIsHealthUnavailable() async throws {
        let source = makeSource()
        await source.connect()

        store.fail(with: CocoaError(.featureUnsupported))
        await source.start()
        #expect(await source.status.state == .notWorking(.healthUnavailable))

        store.fail(with: nil)
        store.add([sample(ago(4), 6.6)])
        await source.start()
        #expect(await source.status.state == .working)
    }

    // MARK: Deleted samples (non-goal)

    @Test func theAnchoredQuerysDeletedObjectsAreIgnored() async throws {
        let samples = [sample(ago(10), 6.2), sample(ago(5), 6.4)]
        store.add(samples)
        let source = makeSource()
        await source.connect()

        store.delete(samples.map(\.id))
        await source.start()
        #expect(try db.readings().map(\.value) == [6.2, 6.4])
    }

    // MARK: Disconnect and reconnect (3.4, 4.6, 7.3)

    @Test func disconnectStopsReadingAndClearsTheFlagAndTheAnchorKeepingWritersAndReadings() async throws {
        store.add([sample(ago(10), 6.2)])
        let source = makeSource()
        await source.connect()

        await source.disconnect()
        #expect(store.observersRunning == 0)
        #expect(store.backgroundDelivery == [true, false])
        #expect(!connectedFlag)
        #expect(try db.healthAnchor() == nil)
        #expect(try db.writers().count == 1)
        #expect(try db.readings().count == 1)
        #expect(await source.status.state == .notConnected)

        // No read while disconnected.
        let reads = store.queries.count
        store.fireObserver {}
        await source.start()
        notifications.post(name: AppleHealthSource.protectedDataAvailable, object: nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(store.queries.count == reads)
    }

    @Test func reconnectingReadsThePrevious90DaysAgain() async throws {
        let deleted = sample(ago(10), 6.2)
        store.add([deleted, sample(ago(5), 6.4)])
        let source = makeSource()
        await source.connect()
        try db.write { try $0.execute(sql: "DELETE FROM reading WHERE value = 6.2") }

        await source.disconnect()
        await source.connect()

        let query = try #require(store.queries.last)
        #expect(query.anchor == nil)
        #expect(query.start != nil)
        #expect(try db.readings().map(\.value).sorted() == [6.2, 6.4])
    }
}

/// A `HealthStore` holding samples in memory. Its anchor is the count of samples added.
final class FakeHealthStore: HealthStore {
    struct Query: Equatable {
        let anchor: Data?
        let start: Date?
    }

    private struct State {
        var samples: [HealthSample] = []
        var deleted: [UUID] = []
        var failure: (any Error)?
        var queries: [Query] = []
        var authorisations = 0
        var backgroundDelivery: [Bool] = []
        var observers: [Observer] = []
    }

    private final class Observer: HealthObservation {
        let update: @Sendable (@escaping @Sendable () -> Void) -> Void
        let running = Mutex(true)

        init(_ update: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void) {
            self.update = update
        }

        func stop() {
            running.withLock { $0 = false }
        }
    }

    private let state = Mutex(State())

    var queries: [Query] { state.withLock { $0.queries } }
    var authorisations: Int { state.withLock { $0.authorisations } }
    var backgroundDelivery: [Bool] { state.withLock { $0.backgroundDelivery } }
    var observersRunning: Int { state.withLock { $0.observers.filter { $0.running.withLock { $0 } }.count } }
    /// The anchor that follows every sample added.
    var anchor: Data { Self.anchor(state.withLock { $0.samples.count }) }

    func add(_ samples: [HealthSample]) {
        state.withLock { $0.samples += samples }
    }

    func delete(_ ids: [UUID]) {
        state.withLock { $0.deleted += ids }
    }

    /// Makes every query throw `failure` until it is set to nil.
    func fail(with failure: (any Error)?) {
        state.withLock { $0.failure = failure }
    }

    /// Calls each running observer's update handler, as HealthKit does when a sample is added.
    func fireObserver(_ completion: @escaping @Sendable () -> Void) {
        for observer in state.withLock({ $0.observers }) where observer.running.withLock({ $0 }) {
            observer.update(completion)
        }
    }

    func requestReadAuthorization() async throws {
        state.withLock { $0.authorisations += 1 }
    }

    func setBackgroundDelivery(_ enabled: Bool) async throws {
        state.withLock { $0.backgroundDelivery.append(enabled) }
    }

    func observe(_ update: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void) -> any HealthObservation {
        let observer = Observer(update)
        state.withLock { $0.observers.append(observer) }
        return observer
    }

    func samples(after anchor: Data?, startingFrom start: Date?) async throws -> HealthBatch {
        try state.withLock { state in
            state.queries.append(Query(anchor: anchor, start: start))
            if let failure = state.failure {
                throw failure
            }
            let from = anchor.flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 0
            let added = state.samples[from...].filter { sample in start.map { sample.start >= $0 } ?? true }
            return HealthBatch(samples: Array(added), deleted: state.deleted, anchor: Self.anchor(state.samples.count))
        }
    }

    private static func anchor(_ count: Int) -> Data {
        Data(String(count).utf8)
    }
}
