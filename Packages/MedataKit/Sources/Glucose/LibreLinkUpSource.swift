import Foundation
import LibreLinkUp
import Platform
import WidgetShared

/// Readings fetched from the user's LibreLinkUp account (glucose design, LibreLinkUp): connecting,
/// and the fetch schedule while it is the `cgm` connection. Every readings request goes through
/// `LibreLinkUpFetcher`, so the app's and the widgets' requests share one limit (5.4, 11.5).
public actor LibreLinkUpSource: GlucoseSource {
    /// The shortest wait between two turns of the foreground task, should the gate still read as
    /// open after a turn because its lock could not be taken.
    static let minimumWait: TimeInterval = 60

    public nonisolated let id = SourceID.libreLinkUp
    public nonisolated let statuses: AsyncStream<SourceStatus>
    /// The status Glucose settings shows.
    public private(set) var status: SourceStatus

    private nonisolated let continuation: AsyncStream<SourceStatus>.Continuation
    private let client: LibreLinkUpClient
    private let gate: RequestGate
    private let fetcher: LibreLinkUpFetcher
    private let widgetFetched: WidgetFetchedStore
    private let credentials: any CredentialStore
    private let ingestor: GlucoseIngestor
    private let scheduler: any RefreshScheduler
    private let stored: SourceDefaults
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Date) async throws -> Void
    private let log: Log
    /// Whether LibreLinkUp is the `cgm` connection: set by `start`, cleared by `stop` (5.8).
    private var selected = false
    /// The foreground task: sleeps until the gate next opens, fetches, repeats (5.3).
    private var loop: Task<Void, Never>?
    /// Moved on by connect, stop and disconnect, so a fetch begun before one of them stores nothing.
    private var generation = 0
    /// Why the last fetch failed; nil once one succeeds. `signInRejected` stops fetching until the
    /// user connects again (5.7).
    private var failure: SourceFailure?
    private var lastReadingAt: Date?
    private var lastSuccessAt: Date?

    /// `directory` is `SharedContainer.glucose`, holding the gate and the widget-fetched file.
    /// `now` and `sleep` are the clock the fetch schedule runs on.
    public init(
        client: LibreLinkUpClient = LibreLinkUpClient(), directory: URL, ingestor: GlucoseIngestor, scheduler: any RefreshScheduler,
        credentials: any CredentialStore = Credentials(), defaults: UserDefaults = .standard,
        now: @escaping @Sendable () -> Date = { .now },
        sleep: @escaping @Sendable (Date) async throws -> Void = { try await Task.sleep(for: .seconds(max(0, $0.timeIntervalSinceNow))) },
        log: Log = Log(category: "glucose")
    ) {
        let gate = RequestGate(directory: directory)
        self.client = client
        self.gate = gate
        fetcher = LibreLinkUpFetcher(client: client, gate: gate, credentials: credentials, log: log)
        self.log = log
        widgetFetched = WidgetFetchedStore(directory: directory)
        self.credentials = credentials
        self.ingestor = ingestor
        self.scheduler = scheduler
        self.now = now
        self.sleep = sleep
        let stored = SourceDefaults(.libreLinkUp, defaults: defaults)
        self.stored = stored
        if let last = stored.status {
            lastReadingAt = last.lastReadingAt
            lastSuccessAt = last.lastSuccessAt
            if stored.connected, case .notWorking(let reason) = last.state {
                failure = reason
            }
        }
        let status = Self.status(
            connected: stored.connected, selected: false, failure: failure, lastReadingAt: lastReadingAt, lastSuccessAt: lastSuccessAt
        )
        self.status = status
        let (statuses, continuation) = AsyncStream.makeStream(of: SourceStatus.self, bufferingPolicy: .bufferingNewest(1))
        continuation.yield(status)
        self.statuses = statuses
        self.continuation = continuation
    }

    // MARK: Connecting (5.1, 5.2, 3.4)

    /// Signs in, then finds the one person the account follows; this is the request of 5.1, and
    /// no readings are requested. Only when both succeed are the email, password and session
    /// stored; on any failure nothing is stored and the failure is thrown for the sign-in sheet.
    /// Clears slow mode, exempts the next delivery (7.2), and starts fetching if selected.
    public func connect(email: String, password: String) async throws(SourceFailure) {
        let session: LibreLinkUpSession
        do {
            let auth = try await client.signIn(email: email, password: password)
            session = LibreLinkUpSession(auth: auth, patientID: try await client.patient(auth))
        } catch {
            log.error("librelinkup_connect_failed", .code(error.rawValue))
            throw SourceFailure(error)
        }
        do {
            try credentials.set(email, for: .libreLinkUpEmail)
            try credentials.set(password, for: .libreLinkUpPassword)
            try session.save(to: credentials)
        } catch {
            log.error("librelinkup_credentials_unwritable", .code(Self.code(error)))
            deleteCredentials()
            throw .credentialsUnavailable
        }
        generation += 1
        gate.reset()
        do {
            try ingestor.exemptNextDelivery()
        } catch {
            log.error("librelinkup_exempt_failed", .code(Self.code(error)))
        }
        stored.connected = true
        failure = nil
        publish()
        if selected {
            await start(.connect)
        }
    }

    /// Stops fetching, then deletes the email, password and session, the widget-fetched file and
    /// slow mode. Every reading stays (3.4). The `cgm` connection is the user's and is left as it is.
    public func disconnect() {
        endFetching()
        deleteCredentials()
        do {
            try widgetFetched.remove()
        } catch {
            log.error("widget_fetched_remove_failed", .code(Self.code(error)))
        }
        gate.reset()
        stored.connected = false
        failure = nil
        publish()
    }

    // MARK: GlucoseSource

    /// `start(.appOpen)`.
    public func start() async {
        await start(.appOpen)
    }

    /// Selects LibreLinkUp, drains the widget-fetched file and fetches if the gate is open, then
    /// keeps the foreground task running. Called at launch, at every app open and by the
    /// background refresh task (5.3); `trigger` names the fetch in the log.
    public func start(_ trigger: ReadTrigger) async {
        selected = true
        // Now, not after the fetch: until then the status would still read `notSelected`.
        publish()
        guard isFetching else { return }
        await refresh(trigger)
        if loop == nil, isFetching {
            loop = Task { await self.run() }
        }
    }

    /// Cancels the foreground task and the background request; the email, password and session
    /// stay (5.8).
    public func stop() {
        selected = false
        endFetching()
        publish()
    }

    // MARK: Fetching (5.3–5.7)

    /// Connected, selected, and not stopped by a rejected sign-in.
    private var isFetching: Bool {
        stored.connected && selected && failure != .signInRejected
    }

    /// The foreground task. Ends when cancelled.
    private func run() async {
        while !Task.isCancelled {
            let wake = max(gate.nextOpening(now: now()), now().addingTimeInterval(Self.minimumWait))
            do {
                try await sleep(wake)
            } catch {
                return
            }
            await refresh(.foreground)
        }
    }

    /// Drains the widget-fetched file, then fetches if the gate grants a slot, then asks for the
    /// background refresh at the gate's next opening.
    private func refresh(_ trigger: ReadTrigger) async {
        guard isFetching else { return }
        let generation = generation
        drainWidgetFetched()
        do {
            switch try await fetcher.fetch(now: now(), trigger: trigger) {
            case .refused:
                break
            case .signedOut:
                guard generation == self.generation else { return }
                stopFetching()
                return
            case .fetched(let points):
                guard generation == self.generation else { return }
                if ingest(points) {
                    failure = nil
                    lastSuccessAt = now()
                }
            }
        } catch {
            // A cancelled request is the source being stopped or the background time ending.
            guard generation == self.generation, !Task.isCancelled else { return }
            if error == .forcedSignIn {
                await signInAgain(generation)
            } else {
                log.error("librelinkup_fetch_failed", .code(error.rawValue))
                failure = SourceFailure(error)
            }
        }
        guard isFetching else { return }
        scheduler.schedule(earliest: gate.nextOpening(now: now()))
        publish()
    }

    /// After a forced sign-in: signs in again with the stored email and password and stores the
    /// session. The readings are requested at the gate's next opening, not now (5.4). A rejected
    /// sign-in stops fetching until the user connects again (5.7).
    private func signInAgain(_ generation: Int) async {
        let email: String?
        let password: String?
        let previous: LibreLinkUpSession?
        do {
            email = try credentials.get(.libreLinkUpEmail)
            password = try credentials.get(.libreLinkUpPassword)
            previous = try LibreLinkUpSession.load(from: credentials)
        } catch {
            failure = .credentialsUnavailable
            return
        }
        guard let email, let password, let previous else {
            stopFetching()
            return
        }
        do {
            let auth = try await client.signIn(email: email, password: password)
            guard generation == self.generation else { return }
            try LibreLinkUpSession(auth: auth, patientID: previous.patientID).save(to: credentials)
            failure = nil
        } catch .signInRejected {
            guard generation == self.generation else { return }
            stopFetching()
        } catch {
            guard generation == self.generation else { return }
            log.error("librelinkup_sign_in_failed", .code(error.rawValue))
            failure = SourceFailure(error)
        }
    }

    /// The stored session is rejected or gone: delete it, show `signInRejected`, and fetch nothing
    /// until the user connects again (5.7).
    private func stopFetching() {
        do {
            try credentials.delete(.libreLinkUpSession)
        } catch {
            log.error("librelinkup_session_delete_failed", .code(Self.code(error)))
        }
        failure = .signInRejected
        endFetching()
        publish()
    }

    /// Cancels the foreground task and the background request, and makes a fetch still running
    /// store nothing.
    private func endFetching() {
        generation += 1
        loop?.cancel()
        loop = nil
        scheduler.cancel()
    }

    /// Stores the points a widget fetched that the app has not yet stored, as a LibreLinkUp
    /// delivery (11.5). Points at or before the delivered-through time were stored at an earlier
    /// drain or were left out by the ingestor; delivering them again would spend the exemption of
    /// 7.2 on nothing.
    private func drainWidgetFetched() {
        let points = widgetFetched.read()
        guard !points.isEmpty else { return }
        let through: Date?
        do {
            through = try ingestor.deliveredThrough()
        } catch {
            log.error("glucose_state_unreadable", .code(Self.code(error)))
            return
        }
        let unstored = points.filter { point in through.map { GlucoseRules.milliseconds(point.time) > GlucoseRules.milliseconds($0) } ?? true }
        if !unstored.isEmpty, ingest(unstored) {
            log.info("widget_fetched_drained", .count(unstored.count))
            publish()
        }
    }

    /// Stores `points` as one LibreLinkUp delivery of `cgm` readings. False when the ingest throws:
    /// nothing is stored and the failure is the state (3.3).
    private func ingest(_ points: [GlucosePoint]) -> Bool {
        guard let latest = points.map(\.time).max() else { return true }
        do {
            try ingestor.ingest(Delivery(source: .libreLinkUp, readings: points.map { IncomingReading(point: $0) }))
        } catch {
            log.error("librelinkup_ingest_failed", .code(Self.code(error)))
            failure = error as? SourceFailure ?? .unrecognised
            return false
        }
        lastReadingAt = max(lastReadingAt ?? latest, latest)
        return true
    }

    private func deleteCredentials() {
        for key in [CredentialKey.libreLinkUpEmail, .libreLinkUpPassword, .libreLinkUpSession] {
            do {
                try credentials.delete(key)
            } catch {
                log.error("librelinkup_credentials_delete_failed", .code(Self.code(error)))
            }
        }
    }

    // MARK: Status (3.2, 5.6, 5.8)

    /// Keeps the status for the next launch and hands it to Glucose settings.
    private func publish() {
        status = Self.status(
            connected: stored.connected, selected: selected, failure: failure, lastReadingAt: lastReadingAt, lastSuccessAt: lastSuccessAt
        )
        stored.status = status
        continuation.yield(status)
    }

    private static func status(connected: Bool, selected: Bool, failure: SourceFailure?, lastReadingAt: Date?, lastSuccessAt: Date?) -> SourceStatus {
        let state: SourceState =
            if !connected { .notConnected }
            else if !selected { .notSelected }
            else if let failure { .notWorking(failure) }
            else { .working }
        return SourceStatus(state: state, lastReadingAt: lastReadingAt, lastSuccessAt: lastSuccessAt)
    }

    private static func code(_ error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain).\(error.code)"
    }
}

extension SourceFailure {
    /// The failure Glucose settings shows for each LibreLinkUp error.
    init(_ error: LibreLinkUpError) {
        self =
            switch error {
            case .signInRejected: .signInRejected
            case .accountStepPending: .accountStepPending
            case .followsNoOne: .followsNoOne
            case .followsSeveral: .followsSeveral
            case .tooFrequent: .tooFrequent
            // Handled by signing in again; shown only if that is not possible.
            case .forcedSignIn: .signInRejected
            case .updateRequired: .updateRequired
            case .unrecognised: .unrecognised
            case .unreachable: .unreachable
            case .credentialsUnavailable: .credentialsUnavailable
            }
    }
}

// MARK: Background refresh

/// Submits and withdraws the request for the background refresh task (glucose design,
/// Schedules). Reached through this protocol so the source builds and tests on macOS; its
/// conformer, `BackgroundRefreshScheduler`, is the only code that imports BackgroundTasks.
public protocol RefreshScheduler: Sendable {
    /// Asks for the task to run no earlier than `earliest`, replacing any earlier request.
    func schedule(earliest: Date)
    /// Withdraws the request.
    func cancel()
}

#if os(iOS)
import BackgroundTasks

/// `BGTaskScheduler` for the `BGAppRefreshTask` `rtob.MeData.glucose.refresh` (5.3).
public struct BackgroundRefreshScheduler: RefreshScheduler {
    public static let identifier = "rtob.MeData.glucose.refresh"
    private static let log = Log(category: "glucose")

    public init() {}

    /// Registers what the task runs. Called once, from `MedataApp.init`, before launch ends: a
    /// second registration of the identifier ends the app.
    public static func register(_ run: @escaping @Sendable () async -> Void) {
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            // `BGTask` is not declared `Sendable`; it is used only to end the task, once.
            nonisolated(unsafe) let task = task
            let work = Task {
                await run()
                task.setTaskCompleted(success: !Task.isCancelled)
            }
            task.expirationHandler = { work.cancel() }
        }
        if !registered {
            log.error("background_refresh_unregistered")
        }
    }

    public func schedule(earliest: Date) {
        let request = BGAppRefreshTaskRequest(identifier: Self.identifier)
        request.earliestBeginDate = earliest
        BGTaskScheduler.shared.submitTaskRequest(request) { error in
            if let error {
                let error = error as NSError
                Self.log.error("background_refresh_unscheduled", .code("\(error.domain).\(error.code)"))
            }
        }
    }

    public func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
    }
}
#endif
