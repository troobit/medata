import Foundation
import Platform
import WidgetShared

/// Glucose that other apps and meters write to Apple Health (glucose design, Apple Health). Reads
/// whenever connected (3.1): each read is one anchored query, delivered whole with the anchor
/// that follows it, so a sample is read once its reading is stored or refused (4.2).
public actor AppleHealthSource: GlucoseSource {
    /// `UIApplication.protectedDataDidBecomeAvailableNotification`, named by its string so this
    /// file builds on macOS: the phone has been unlocked and Apple Health can be read again (4.3).
    public static let protectedDataAvailable = Notification.Name("UIApplicationProtectedDataDidBecomeAvailable")
    /// How far back the first read goes (4.1).
    static let firstReadSpan: TimeInterval = 90 * 86_400

    public nonisolated let id = SourceID.appleHealth
    public nonisolated let statuses: AsyncStream<SourceStatus>
    /// The status Glucose settings shows.
    public private(set) var status: SourceStatus

    private nonisolated let continuation: AsyncStream<SourceStatus>.Continuation
    private let store: any HealthStore
    private let ingestor: GlucoseIngestor
    private let stored: SourceDefaults
    private let log: Log
    private let notifications: NotificationCenter
    private var observation: (any HealthObservation)?
    /// The observer for `protectedDataAvailable`, while the observer query runs.
    private var unlockObserver: (any NSObjectProtocol)?
    /// The read running or last run; each read waits for the one before, so it starts from the
    /// anchor that one stored.
    private var lastRead: Task<Void, Never>?
    /// Moved on by connect and disconnect, so a read begun before either stores nothing.
    private var generation = 0
    /// Why the last read failed; nil once a read succeeds.
    private var failure: SourceFailure?
    /// The latest start date of the samples delivered since connecting (12.1).
    private var lastReadingAt: Date?

    /// `notifications` is where the system posts `protectedDataAvailable`.
    public init(
        store: any HealthStore, ingestor: GlucoseIngestor, defaults: UserDefaults = .standard, notifications: NotificationCenter = .default,
        log: Log = Log(category: "glucose")
    ) {
        self.store = store
        self.ingestor = ingestor
        self.notifications = notifications
        self.log = log
        let stored = SourceDefaults(.appleHealth, defaults: defaults)
        self.stored = stored
        if stored.connected, let last = stored.status {
            lastReadingAt = last.lastReadingAt
            if case .notWorking(let reason) = last.state {
                failure = reason
            }
        }
        let status = Self.status(connected: stored.connected, failure: failure, lastReadingAt: lastReadingAt)
        self.status = status
        let (statuses, continuation) = AsyncStream.makeStream(of: SourceStatus.self, bufferingPolicy: .bufferingNewest(1))
        continuation.yield(status)
        self.statuses = statuses
        self.continuation = continuation
    }

    // MARK: Connecting (4.1, 4.6, 3.4)

    /// Asks for read access, then reads the previous 90 days. HealthKit does not say whether read
    /// access was denied, so a denied source shows `noReadingsReceived` (4.4).
    public func connect() async {
        do {
            try await store.requestReadAuthorization()
        } catch {
            log.error("health_authorisation_failed", .code(Self.code(error)))
            failure = .healthUnavailable
            publish()
            return
        }
        do {
            try ingestor.clearHealthAnchor()
        } catch {
            log.error("health_anchor_clear_failed", .code(Self.code(error)))
            return
        }
        generation += 1
        stored.connected = true
        failure = nil
        lastReadingAt = nil
        publish()
        await start(.connect)
    }

    /// Stops reading, then clears the connected flag and the anchor. Writers and readings stay (3.4).
    public func disconnect() async {
        generation += 1
        stored.connected = false
        failure = nil
        await stop()
        do {
            try ingestor.clearHealthAnchor()
        } catch {
            log.error("health_anchor_clear_failed", .code(Self.code(error)))
        }
        publish()
    }

    // MARK: Writers (4.5)

    /// Every app or device that has written a sample read, with the provenance its samples are
    /// read as, for Glucose settings.
    public func writers() throws -> [HealthWriter] {
        try ingestor.healthWriters()
    }

    /// Reads `bundleID`'s later samples as `provenance`; stored readings stay as they are.
    public func setProvenance(_ provenance: Provenance, forWriter bundleID: String) throws {
        try ingestor.setHealthWriter(bundleID, provenance: provenance)
    }

    // MARK: GlucoseSource

    /// `start(.appOpen)`.
    public func start() async {
        await start(.appOpen)
    }

    /// Runs the observer query and background delivery when connected, and reads again when the
    /// phone is unlocked; then reads. Called at launch and at every app open (4.2, 4.3);
    /// `trigger` names the read in the log.
    public func start(_ trigger: ReadTrigger) async {
        guard stored.connected else {
            publish()
            return
        }
        if observation == nil {
            observation = store.observe { completion in
                // The completion handler is called once the read has stored its samples, or failed.
                Task {
                    await self.read(.observer)
                    completion()
                }
            }
            unlockObserver = notifications.addObserver(forName: Self.protectedDataAvailable, object: nil, queue: nil) { [weak self] _ in
                guard let self else { return }
                Task { await self.read(.protectedData) }
            }
            do {
                try await store.setBackgroundDelivery(true)
            } catch {
                log.error("health_background_delivery_failed", .code(Self.code(error)))
            }
        }
        await read(trigger)
    }

    /// Stops the observer query, the unlock observer and background delivery; the connection stays.
    public func stop() async {
        guard let observation else { return }
        observation.stop()
        self.observation = nil
        unlockObserver.map(notifications.removeObserver)
        unlockObserver = nil
        do {
            try await store.setBackgroundDelivery(false)
        } catch {
            log.error("health_background_delivery_failed", .code(Self.code(error)))
        }
    }

    // MARK: Reading (4.2, 4.3)

    /// One anchored read, after any read already running.
    func read(_ trigger: ReadTrigger) async {
        let previous = lastRead
        let next = Task {
            await previous?.value
            await self.readOnce(trigger)
        }
        lastRead = next
        await next.value
    }

    /// Reads from the stored anchor, or the previous 90 days with none, and delivers the samples
    /// with the anchor that follows them. A locked phone changes nothing; the read is run again
    /// when protected data becomes available and at app open (4.3). Logs the trigger and the
    /// number of samples the query returned.
    private func readOnce(_ trigger: ReadTrigger) async {
        guard stored.connected else { return }
        let generation = generation
        let anchor: Data?
        let writers: [String: Provenance]
        do {
            anchor = try ingestor.healthAnchor()
            writers = Dictionary(try ingestor.healthWriters().map { ($0.bundleID, $0.provenance) }) { first, _ in first }
        } catch {
            log.error("health_state_unreadable", .code(Self.code(error)))
            return
        }
        let batch: HealthBatch
        do {
            batch = try await store.samples(after: anchor, startingFrom: anchor == nil ? Date.now.addingTimeInterval(-Self.firstReadSpan) : nil)
        } catch HealthStoreError.databaseInaccessible {
            log.info("health_locked")
            return
        } catch {
            guard generation == self.generation else { return }
            log.error("health_query_failed", .code(Self.code(error)))
            failure = .healthUnavailable
            publish()
            return
        }
        guard generation == self.generation else { return }
        log.info("health_read", .code(trigger.rawValue), .count(batch.samples.count))
        deliver(batch, writers: writers)
    }

    /// Stores `batch` as one delivery. A sample's provenance is its writer's setting now; a writer
    /// first seen is `cgm` (1.2, 4.5). Deleted samples are ignored.
    private func deliver(_ batch: HealthBatch, writers: [String: Provenance]) {
        let readings = batch.samples.map { sample in
            IncomingReading(
                point: GlucosePoint(
                    time: sample.start, mmol: (sample.mmol * 10).rounded(.toNearestOrAwayFromZero) / 10,
                    provenance: writers[sample.writerBundleID] ?? .cgm, seq: nil
                ),
                healthSampleID: sample.id
            )
        }
        var seen: [String: HealthWriter] = [:]
        for sample in batch.samples {
            seen[sample.writerBundleID] = HealthWriter(
                bundleID: sample.writerBundleID, name: sample.writerName, provenance: writers[sample.writerBundleID] ?? .cgm
            )
        }
        do {
            try ingestor.ingest(Delivery(source: .appleHealth, readings: readings, healthAnchor: batch.anchor, healthWriters: Array(seen.values)))
        } catch {
            // Nothing is stored, the anchor included, so the same samples come at the next read.
            log.error("health_ingest_failed", .code(Self.code(error)))
            failure = error as? SourceFailure ?? .unrecognised
            publish()
            return
        }
        failure = nil
        if let latest = batch.samples.map(\.start).max() {
            lastReadingAt = max(lastReadingAt ?? latest, latest)
        }
        publish()
    }

    // MARK: Status (3.2, 4.4)

    /// Keeps the status for the next launch and hands it to Glucose settings.
    private func publish() {
        status = Self.status(connected: stored.connected, failure: failure, lastReadingAt: lastReadingAt)
        stored.status = status
        continuation.yield(status)
    }

    private static func status(connected: Bool, failure: SourceFailure?, lastReadingAt: Date?) -> SourceStatus {
        let state: SourceState =
            if !connected { failure.map { .notWorking($0) } ?? .notConnected }
            else if let failure { .notWorking(failure) }
            else if lastReadingAt == nil { .noReadingsReceived }
            else { .working }
        return SourceStatus(state: state, lastReadingAt: lastReadingAt)
    }

    private static func code(_ error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain).\(error.code)"
    }
}
