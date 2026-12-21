import Foundation
import LibreLinkUp
import Platform
import WidgetShared

/// Glucose that other apps and meters write to Apple Health (glucose 4). Each read is one
/// delivery carrying the anchor that follows it, so a sample counts as read only once its reading
/// is stored or refused (4.2).
public actor AppleHealthSource: GlucoseSource {
    /// The first read after connecting goes this far back (4.1).
    static let firstRead: TimeInterval = 90 * 24 * 3600

    public nonisolated let id = SourceID.appleHealth
    public nonisolated let statuses: AsyncStream<SourceStatus>

    private let published: AsyncStream<SourceStatus>.Continuation
    private let ingestor: GlucoseIngestor
    private let health: any HealthStore
    private let store: SourceStatusStore
    private let now: @Sendable () -> Date
    private let log: Log

    /// Follows the observer query while the source is started.
    private var observer: Task<Void, Never>?
    /// The read that is running or was last run; the next waits for it, so each starts from the
    /// anchor the one before stored.
    private var reading: Task<Void, Never>?
    /// Counts connections and disconnections, so a read that outlives one stores nothing.
    private var epoch = 0
    private var failure: SourceFailure?
    /// The time of the latest sample ever delivered; nil until one has been (4.4).
    private var lastReadingAt: Date?

    public init(
        ingestor: GlucoseIngestor, health: any HealthStore, defaults: UserDefaults, log: Log = Log(category: "glucose"),
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.ingestor = ingestor
        self.health = health
        self.log = log
        self.now = now
        store = SourceStatusStore(.appleHealth, defaults: defaults)
        let stored = store.status
        lastReadingAt = stored?.lastReadingAt
        if case .notWorking(let failure) = stored?.state { self.failure = failure }
        (statuses, published) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    // MARK: State (3.2, 4.4)

    /// HealthKit does not reveal that read access was denied, so there is no denied state:
    /// connected with nothing ever delivered is `noReadingsReceived`.
    public var status: SourceStatus {
        let state: SourceState =
            if let failure { .notWorking(failure) }
            else if !store.connected { .notConnected }
            else if lastReadingAt == nil { .noReadingsReceived }
            else { .working }
        return SourceStatus(state: state, lastReadingAt: lastReadingAt)
    }

    private func publish() {
        let status = status
        store.status = status
        published.yield(status)
    }

    // MARK: Connecting (4.1, 4.6)

    /// Asks for read access to blood glucose, sharing nothing, then reads the previous 90 days.
    public func connect() async {
        do {
            try await health.requestReadAuthorisation()
            try ingestor.clearHealthAnchor()
        } catch {
            failed(error, as: .healthUnavailable)
            publish()
            return
        }
        epoch += 1
        store.connected = true
        failure = nil
        publish()
        await start()
    }

    // MARK: GlucoseSource

    /// Reads what was added since the last read, and from then on whenever HealthKit says there
    /// is more, in the background too (4.2). Called at launch and at every app open.
    public func start() async {
        guard store.connected else { return }
        if observer == nil {
            // Held before anything is awaited, so a second `start()` meanwhile makes no second query.
            let updates = health.observe()
            observer = Task {
                for await update in updates {
                    await read(.observer)
                    // After the samples are stored or refused, and after a failure too.
                    update.completed()
                }
            }
            do {
                try await health.setBackgroundDelivery(true)
            } catch {
                log.error("health_background_delivery_failed", .code(Self.code(error)))
            }
        }
        await read(.appOpen)
    }

    /// Stops the queries. The connection stays.
    public func stop() {
        observer?.cancel()
        observer = nil
    }

    /// Stops the queries and background delivery and forgets the connection and the anchor.
    /// The writers and every reading stay (3.4).
    public func disconnect() async {
        stop()
        epoch += 1
        store.connected = false
        failure = nil
        lastReadingAt = nil
        do {
            try await health.setBackgroundDelivery(false)
            try ingestor.clearHealthAnchor()
        } catch {
            log.error("health_disconnect_incomplete", .code(Self.code(error)))
        }
        publish()
    }

    /// The phone was unlocked: reads what could not be read while it was locked (4.3).
    public func protectedDataBecameAvailable() async {
        await read(.protectedData)
    }

    // MARK: Reading

    private func read(_ trigger: GlucoseLog.HealthTrigger) async {
        let previous = reading
        let next = Task {
            await previous?.value
            await readOnce(trigger)
        }
        reading = next
        await next.value
    }

    private func readOnce(_ trigger: GlucoseLog.HealthTrigger) async {
        guard store.connected else { return }
        let epoch = epoch
        do {
            let anchor = try ingestor.healthAnchor()
            let result = try await health.read(anchor: anchor, since: anchor == nil ? now() - Self.firstRead : nil)
            guard epoch == self.epoch else { return }
            let stored = try ingest(result).stored
            log.info(GlucoseLog.healthRead(trigger, samples: result.samples.count, stored: stored))
            if let latest = result.samples.map(\.start).max() {
                lastReadingAt = max(lastReadingAt ?? latest, latest)
            }
            failure = nil
        } catch HealthStoreError.inaccessible {
            // Locked: nothing changes, and the anchor brings the same samples at the next read (4.3).
            return
        } catch {
            guard epoch == self.epoch else { return }
            failed(error, as: error is IngestError ? .unrecognised : .healthUnavailable)
        }
        publish()
    }

    /// One delivery: the readings, the anchor that follows them and the writers seen. A writer's
    /// provenance is its setting now; one not seen before is `cgm` (4.5).
    private func ingest(_ result: HealthRead) throws -> IngestResult {
        do {
            let known = Dictionary(try ingestor.healthWriters().map { ($0.bundleID, $0.provenance) }) { first, _ in first }
            var writers: [String: HealthWriter] = [:]
            let readings = result.samples.map { sample in
                let provenance = known[sample.writerBundleID] ?? .cgm
                writers[sample.writerBundleID] = HealthWriter(bundleID: sample.writerBundleID, name: sample.writerName, provenance: provenance)
                let mmol = (sample.mmol * 10).rounded() / 10
                return IncomingReading(point: GlucosePoint(time: sample.start, mmol: mmol, provenance: provenance, seq: nil), healthSampleID: sample.id)
            }
            let delivery = Delivery(
                source: .appleHealth, readings: readings, healthAnchor: result.anchor,
                healthWriters: writers.values.sorted { $0.bundleID < $1.bundleID }
            )
            return try ingestor.ingest(delivery)
        } catch {
            // Whatever stops the delivery being stored is shown as the samples not being recognised.
            throw error as? IngestError ?? IngestError.unrecognised
        }
    }

    private func failed(_ error: any Error, as failure: SourceFailure) {
        self.failure = failure
        log.error("health_read_failed", .code(failure.rawValue), .code(Self.code(error)))
    }

    private static func code(_ error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain).\(error.code)"
    }
}
