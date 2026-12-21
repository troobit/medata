import Foundation
import LibreLinkUp
import Platform
import WidgetShared

/// Asks the system for the background refresh task. `BGTaskScheduler` in the app; reached through
/// this so the source builds and is tested on the Mac.
public protocol RefreshScheduler: Sendable {
    /// Asks for the task no earlier than `earliest`, in place of any earlier request.
    func schedule(earliest: Date)
    /// Withdraws the request.
    func cancel()
}

/// Readings fetched from the user's LibreLinkUp account (glucose 5): connecting, the fetch
/// schedule, and what a failure does. Every request is made by the `LibreLinkUp` module.
public actor LibreLinkUpSource: GlucoseSource {
    /// The background refresh task (glucose design, Schedules).
    public static let refreshTask = "rtob.MeData.glucose.refresh"

    public nonisolated let id = SourceID.libreLinkUp
    public nonisolated let statuses: AsyncStream<SourceStatus>

    private let published: AsyncStream<SourceStatus>.Continuation
    private let ingestor: GlucoseIngestor
    private let client: LibreLinkUpClient
    private let fetcher: LibreLinkUpFetcher
    private let gate: RequestGate
    private let widgetFetched: WidgetFetchedStore
    private let credentials: any CredentialStore
    private let scheduler: any RefreshScheduler
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let store: SourceStatusStore
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private let log: Log

    /// Sleeps until the gate next opens, fetches, and repeats, while the app runs (5.3).
    private var schedule: Task<Void, Never>?
    /// The last cycle begun, which the next waits for.
    private var cycling: Task<Void, Never>?
    /// Counts stops, connections and disconnections, so a fetch that outlives one stores nothing.
    private var epoch = 0
    private var failure: SourceFailure?
    private var lastReadingAt: Date?
    private var lastSuccessAt: Date?

    /// `container` is `SharedContainer.glucose`. `log` is also the fetcher's. `now` is the clock
    /// the gate is asked with, and `sleep` waits that many seconds.
    public init(
        ingestor: GlucoseIngestor, client: LibreLinkUpClient = LibreLinkUpClient(), container: URL, credentials: any CredentialStore,
        scheduler: any RefreshScheduler, defaults: UserDefaults, log: Log = Log(category: "glucose"),
        now: @escaping @Sendable () -> Date = { .now },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.ingestor = ingestor
        self.log = log
        self.client = client
        self.credentials = credentials
        self.scheduler = scheduler
        self.defaults = defaults
        self.now = now
        self.sleep = sleep
        gate = RequestGate(directory: container)
        widgetFetched = WidgetFetchedStore(directory: container)
        fetcher = LibreLinkUpFetcher(client: client, gate: gate, credentials: credentials, log: log, now: now)
        store = SourceStatusStore(.libreLinkUp, defaults: defaults)
        let stored = store.status
        lastReadingAt = stored?.lastReadingAt
        lastSuccessAt = stored?.lastSuccessAt
        if case .notWorking(let failure) = stored?.state { self.failure = failure }
        (statuses, published) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    // MARK: State (3.2, 5.6, 5.8)

    public var status: SourceStatus {
        let state: SourceState =
            if !store.connected { .notConnected }
            else if !selected { .notSelected }
            else if let failure { .notWorking(failure) }
            else { .working }
        return SourceStatus(state: state, lastReadingAt: lastReadingAt, lastSuccessAt: lastSuccessAt)
    }

    private var selected: Bool {
        GlucoseSettings(defaults: defaults).cgmConnection == .libreLinkUp
    }

    /// Connected, selected, and not waiting for the user to enter the email and password again (5.7, 5.8).
    private var reads: Bool {
        store.connected && selected && failure != .signInRejected
    }

    private func publish() {
        let status = status
        store.status = status
        published.yield(status)
    }

    // MARK: Connecting (5.1, 5.2)

    /// Signs in and counts the people the account follows; these confirm the email and password
    /// and ask for no readings. Only when both succeed is anything stored. Nil on success,
    /// otherwise why it failed, with everything as it was before.
    @discardableResult
    public func connect(email: String, password: String) async -> SourceFailure? {
        let session: LibreLinkUpSession
        do {
            let signIn = try await client.signIn(email: email, password: password)
            session = signIn.session(patientID: try await client.patient(of: signIn.session(patientID: "")))
        } catch {
            log.error("libre_connect_failed", .code(error.rawValue))
            return Self.failure(error)
        }
        do {
            try credentials.set(email, for: .libreLinkUpEmail)
            try credentials.set(password, for: .libreLinkUpPassword)
            try session.save(to: credentials)
            // The first delivery after connecting is stored whatever its times (7.2).
            try ingestor.exemptNextDelivery()
        } catch {
            deleteCredentials()
            log.error("libre_connect_not_stored", .code(Self.code(error)))
            return .credentialsUnavailable
        }
        halt()
        gate.reset()
        store.connected = true
        failure = nil
        lastSuccessAt = nil
        lastReadingAt = nil
        publish()
        // The schedule starts and this returns; the first fetch is the schedule's, not the connection's.
        await start()
        return nil
    }

    // MARK: GlucoseSource

    /// Stores what the widgets fetched, fetches if the gate is open, and keeps fetching each
    /// time it opens. Called at launch and at every app open; does nothing unless LibreLinkUp is
    /// connected and is the selected `cgm` connection (5.3, 5.8).
    public func start() async {
        // Published before the fetch too: selected again with the gate closed, nothing is fetched
        // for up to an interval, and the state must stop saying `Not selected` meanwhile (5.8).
        publish()
        guard reads else { return }
        let epoch = epoch
        if schedule == nil {
            schedule = Task {
                // The first cycle is this app open's; the ones after are the schedule's own.
                var trigger = GlucoseLog.FetchTrigger.appOpen
                while true {
                    await cycle(trigger)
                    trigger = .foreground
                    // Stopped, disconnected or rejected meanwhile: the schedule is over.
                    guard !Task.isCancelled, epoch == self.epoch else { return }
                    // When the gate did not move, a slot was not spent: wait one interval.
                    let wait = gate.nextOpening(now: now()).timeIntervalSince(now())
                    do {
                        try await sleep(wait > 0 ? wait : RequestGate.interval)
                    } catch {
                        return
                    }
                }
            }
        } else {
            await cycle(.appOpen)
        }
    }

    /// Cancels the fetch schedule and the background task request. The email, the password and
    /// the session stay (5.8).
    public func stop() {
        halt()
        publish()
    }

    /// Stops, then removes the email, the password, the session, what the widgets fetched and
    /// slow mode. Every reading stays (3.4).
    public func disconnect() {
        halt()
        deleteCredentials()
        widgetFetched.remove()
        gate.reset()
        store.connected = false
        failure = nil
        lastSuccessAt = nil
        lastReadingAt = nil
        publish()
    }

    /// What the background refresh task runs: after any cycle in flight, store what the widgets
    /// fetched, fetch if the gate is open, and ask for the task again (5.3).
    public func backgroundRefresh() async {
        guard reads else { return }
        await cycle(.backgroundTask)
    }

    private func halt() {
        epoch += 1
        schedule?.cancel()
        schedule = nil
        scheduler.cancel()
    }

    // MARK: Fetching (5.3–5.7)

    /// One cycle at a time: each waits for the one before. The background task's cycle then ends
    /// after a fetch the schedule has in flight, not while it runs, so the system does not suspend
    /// the app in the middle of it.
    private func cycle(_ trigger: GlucoseLog.FetchTrigger) async {
        let previous = cycling
        let next = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await cycleOnce(trigger)
        }
        cycling = next
        await withTaskCancellationHandler {
            await next.value
        } onCancel: {
            // Stopped, or out of background time: the cycle waited for ends too, and with each its request.
            previous?.cancel()
            next.cancel()
        }
    }

    private func cycleOnce(_ trigger: GlucoseLog.FetchTrigger) async {
        let epoch = epoch
        guard reads else { return }
        drain()
        // A widget's request was answered 401, or the sign-in after one did not go through: the
        // app signs in before any readings are asked for again.
        if gate.needsSignIn {
            await signInAgain()
            publish()
            guard epoch == self.epoch, reads else { return }
        }
        await fetch(trigger)
        guard epoch == self.epoch, reads else { return }
        scheduler.schedule(earliest: gate.nextOpening(now: now()))
    }

    /// The points a widget fetched that are timed after the delivered-through time go in as a
    /// LibreLinkUp delivery; the delivered-through time then passes them, so the widgets drop them
    /// at their next write (glucose design, Snapshot). The app does not remove the file, so the
    /// points at or before it were delivered at an earlier drain: delivered again they would store
    /// nothing and spend the exemption of 7.2 (decision Q25).
    private func drain() {
        let points = widgetFetched.read()
        guard !points.isEmpty else { return }
        do {
            let through = try ingestor.cgmDeliveredThrough().map(GlucoseRules.milliseconds(of:))
            let undelivered = points.filter { point in through.map { GlucoseRules.milliseconds(of: point.time) > $0 } ?? true }
            guard !undelivered.isEmpty else { return }
            try ingest(undelivered)
            log.info(GlucoseLog.widgetDrain(points: undelivered.count))
        } catch {
            log.error("libre_widget_points_not_stored", .code(Self.code(error)))
        }
    }

    /// One fetch. A failure leaves every stored reading and the last success, and becomes the
    /// state; the next opening tries again (5.6).
    private func fetch(_ trigger: GlucoseLog.FetchTrigger) async {
        let epoch = epoch
        do {
            guard let points = try await fetcher.fetch(trigger) else { return }
            // Stopped or disconnected meanwhile: what came back is not read (5.8).
            guard epoch == self.epoch else { return }
            do {
                try ingest(points)
                lastSuccessAt = now()
                failure = nil
            } catch {
                failure = .unrecognised
                log.error("libre_readings_not_stored", .code(Self.code(error)))
            }
        } catch .forcedSignIn {
            guard epoch == self.epoch else { return }
            await signInAgain()
        } catch {
            guard epoch == self.epoch else { return }
            failure = Self.failure(error)
            log.error("libre_fetch_failed", .code(error.rawValue))
        }
        publish()
    }

    /// One delivery of `cgm` readings, the history included (1.2, 5.3).
    private func ingest(_ points: [GlucosePoint]) throws {
        let readings = points.map { IncomingReading(point: GlucosePoint(time: $0.time, mmol: $0.mmol, provenance: .cgm, seq: nil)) }
        try ingestor.ingest(Delivery(source: .libreLinkUp, readings: readings))
        if let latest = points.map(\.time).max() {
            lastReadingAt = max(lastReadingAt ?? latest, latest)
        }
    }

    /// After a 401, which the fetcher has recorded in the gate: signs in with the stored email
    /// and password and stores the session. Readings are asked for at the next gate opening, not
    /// now. A rejection deletes the session and ends fetching until the user connects again (5.7).
    private func signInAgain() async {
        let epoch = epoch
        do {
            try await storeNewSession()
        } catch {
            guard epoch == self.epoch else { return }
            failure = Self.failure(error)
            log.error("libre_sign_in_again_failed", .code(error.rawValue))
            if error == .signInRejected {
                try? credentials.delete(.libreLinkUpSession)
                halt()
            }
        }
    }

    private func storeNewSession() async throws(LibreLinkUpError) {
        let epoch = epoch
        guard let old = try LibreLinkUpSession.read(from: credentials) else { return }
        let email: String?
        let password: String?
        do {
            email = try credentials.get(.libreLinkUpEmail)
            password = try credentials.get(.libreLinkUpPassword)
        } catch {
            throw .credentialsUnavailable
        }
        // With no email or password stored there is nothing to sign in with.
        guard let email, let password else { throw .signInRejected }
        let signIn = try await client.signIn(email: email, password: password, host: old.host)
        guard epoch == self.epoch else { return }
        do {
            try signIn.session(patientID: old.patientID).save(to: credentials)
        } catch {
            throw .credentialsUnavailable
        }
        gate.recordSignedIn()
    }

    private func deleteCredentials() {
        for key in [CredentialKey.libreLinkUpEmail, .libreLinkUpPassword, .libreLinkUpSession] {
            do {
                try credentials.delete(key)
            } catch {
                log.error("libre_credential_not_removed", .code(Self.code(error)))
            }
        }
    }

    // MARK: Failures

    /// Each LibreLinkUp failure as the source shows it.
    static func failure(_ error: LibreLinkUpError) -> SourceFailure {
        switch error {
        case .unrecognised: .unrecognised
        // A forced sign-in that could not be put right is the email and password no longer being accepted.
        case .signInRejected, .forcedSignIn: .signInRejected
        case .accountStepPending: .accountStepPending
        case .followsNoOne: .followsNoOne
        case .followsSeveral: .followsSeveral
        case .tooFrequent: .tooFrequent
        case .updateRequired: .updateRequired
        case .unreachable: .unreachable
        case .credentialsUnavailable: .credentialsUnavailable
        }
    }

    private static func code(_ error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain).\(error.code)"
    }
}
