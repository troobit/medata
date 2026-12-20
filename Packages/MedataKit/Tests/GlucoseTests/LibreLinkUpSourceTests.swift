import Foundation
import LibreLinkUp
import Platform
import Synchronization
import Testing
import WidgetShared
@testable import Glucose

/// The LibreLinkUp source over a stub transport, the real gate in a temporary directory, a clock
/// and a sleep the test drives (glucose 3.2, 3.4, 5.1–5.8, 7.2, 11.5).
final class LibreLinkUpSourceTests {
    private let database: GlucoseDatabase
    private let suite = "LibreLinkUpSourceTests-\(UUID())"
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let container = FileManager.default.temporaryDirectory.appending(path: "LibreLinkUpSourceTests-\(UUID())", directoryHint: .isDirectory)
    private let transport = StubTransport()
    private let credentials = MemoryCredentials()
    private let scheduler = FakeScheduler()
    private let sleeper = Sleeper()
    private let clock = TestClock()
    private var gate: RequestGate { RequestGate(directory: container) }
    private var widgetFetched: WidgetFetchedStore { WidgetFetchedStore(directory: container) }

    init() throws {
        database = try GlucoseDatabase()
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: container)
    }

    private var now: Date { clock.now }

    private func advance(_ seconds: TimeInterval) {
        clock.advance(seconds)
    }

    private func source() -> LibreLinkUpSource {
        LibreLinkUpSource(
            ingestor: database.ingestor, client: LibreLinkUpClient(transport: transport), container: container, credentials: credentials,
            scheduler: scheduler, defaults: defaults, log: database.lines.log, now: { [clock] in clock.now },
            sleep: { [sleeper] in try await sleeper.sleep($0) }
        )
    }

    /// A source that has connected with the gate closed, so nothing has been fetched, and whose
    /// schedule is asleep until the gate opens.
    private func connected() async throws -> LibreLinkUpSource {
        #expect(gate.claim(now: now))
        let source = source()
        transport.queue(Recorded.signIn)
        transport.queue(Recorded.connections(["patient-1"]))
        #expect(await source.connect(email: "a@example.com", password: "secret") == nil)
        try await eventually { self.sleeper.sleeps.count == 1 }
        return source
    }

    /// The gate opens and the schedule wakes; returns once it is asleep again.
    private func nextOpening() async throws {
        let sleeps = sleeper.sleeps.count
        advance(sleeper.sleeps.last ?? 0)
        sleeper.wake()
        try await eventually { self.sleeper.sleeps.count == sleeps + 1 }
    }

    private var paths: [String] { transport.requests.map { $0.url?.path() ?? "" } }

    private func point(_ mmol: Double, at time: Date) -> GlucosePoint {
        GlucosePoint(time: time, mmol: mmol, provenance: .cgm, seq: nil)
    }

    private func stored(_ key: CredentialKey) -> String? {
        try? credentials.get(key)
    }

    // MARK: Connecting (5.1, 5.2, 5.5, 7.2)

    @Test func theSourceIsNotConnectedAtFirst() async {
        #expect(await source().status == SourceStatus(state: .notConnected))
    }

    @Test func connectSignsInThenAsksForConnectionsAndMakesNoReadingsRequest() async throws {
        let source = try await connected()

        #expect(paths == ["/llu/auth/login", "/llu/connections"])
        #expect(await source.status == SourceStatus(state: .working))
    }

    @Test func connectStoresTheEmailThePasswordAndTheSession() async throws {
        _ = try await connected()

        #expect(stored(.libreLinkUpEmail) == "a@example.com")
        #expect(stored(.libreLinkUpPassword) == "secret")
        let session = try #require(try LibreLinkUpSession.read(from: credentials))
        #expect(session.token == "jwt-token")
        #expect(session.patientID == "patient-1")
        #expect(session.host == LibreLinkUpClient.firstHost)
        #expect(session.accountID == LibreLinkUpSignIn.accountID(forUser: "user-1234"))
        #expect(SourceStatusStore(.libreLinkUp, defaults: defaults).connected)
    }

    @Test(arguments: [
        ([Recorded.rejected], SourceFailure.signInRejected),
        ([Recorded.accountStep], .accountStepPending),
        ([Recorded.signIn, Recorded.connections([])], .followsNoOne),
        ([Recorded.signIn, Recorded.connections(["patient-1", "patient-2"])], .followsSeveral),
        ([Recorded.signIn, "not json"], .unrecognised),
        ([Recorded.signIn], .unreachable),
    ])
    func onAnyFailureConnectStoresNothing(answers: [String], failure: SourceFailure) async throws {
        let source = source()
        answers.forEach { transport.queue($0) }

        #expect(await source.connect(email: "a@example.com", password: "secret") == failure)

        #expect(stored(.libreLinkUpEmail) == nil)
        #expect(stored(.libreLinkUpPassword) == nil)
        #expect(stored(.libreLinkUpSession) == nil)
        #expect(await source.status == SourceStatus(state: .notConnected))
        #expect(try !database.state().exemptNextDelivery)
        #expect(!paths.contains { $0.hasSuffix("/graph") })
    }

    @Test func aFailedConnectLeavesAnEarlierConnectionAsItWas() async throws {
        let source = try await connected()
        transport.queue(Recorded.rejected)

        #expect(await source.connect(email: "b@example.com", password: "wrong") == .signInRejected)

        #expect(stored(.libreLinkUpEmail) == "a@example.com")
        #expect(await source.status.state == .working)
    }

    @Test func connectingEndsSlowModeAndExemptsTheNextDelivery() async throws {
        gate.recordTooFrequent()

        _ = try await connected()

        #expect(gate.nextOpening(now: now) == now + 300)
        #expect(try database.state().exemptNextDelivery)
    }

    @Test func afterConnectingTheFirstFetchIsTheSchedules() async throws {
        let source = source()
        transport.queue(Recorded.signIn)
        transport.queue(Recorded.connections(["patient-1"]))
        transport.queue(Recorded.graph)

        // The gate is open, so the schedule fetches as soon as it starts.
        await source.connect(email: "a@example.com", password: "secret")
        try await eventually { self.sleeper.sleeps.count == 1 }

        #expect(paths == ["/llu/auth/login", "/llu/connections", "/llu/connections/patient-1/graph"])
        #expect(try database.readings().count == 3)
    }

    @Test func connectingWhileTheSensorIsSelectedReadsNothing() async throws {
        GlucoseSettings(cgmConnection: .sensor).save(to: defaults)
        let source = source()
        transport.queue(Recorded.signIn)
        transport.queue(Recorded.connections(["patient-1"]))

        #expect(await source.connect(email: "a@example.com", password: "secret") == nil)
        try await settle()

        #expect(paths == ["/llu/auth/login", "/llu/connections"])
        #expect(await source.status.state == .notSelected)
        #expect(sleeper.sleeps.isEmpty)
    }

    // MARK: Fetching (1.2, 5.3)

    @Test func aFetchIsOneLibreLinkUpDeliveryOfCgmReadingsHistoryIncluded() async throws {
        let source = try await connected()
        transport.queue(Recorded.graph)

        try await nextOpening()

        let readings = try database.readings()
        #expect(readings.map(\.value) == [5.5, 5.8, 6.0])
        #expect(readings.allSatisfy { $0.kind == "cgm" && $0.mark == "libreLinkUp" })
        // One delivery: the exemption a connection sets is spent by it.
        #expect(try !database.state().exemptNextDelivery)
        #expect(await source.status == SourceStatus(state: .working, lastReadingAt: Recorded.latest, lastSuccessAt: now))
    }

    @Test func theScheduleSleepsUntilTheGateNextOpensAndFetchesAgain() async throws {
        _ = try await connected()
        #expect(sleeper.sleeps == [300])
        transport.queue(Recorded.graph)
        try await nextOpening()
        #expect(sleeper.sleeps == [300, 300])

        transport.queue(Recorded.graph)
        try await nextOpening()

        #expect(paths.filter { $0.hasSuffix("/graph") }.count == 2)
    }

    @Test func startFetchesAtOnceIfTheGateIsOpen() async throws {
        let source = try await connected()
        advance(300)
        transport.queue(Recorded.graph)

        // App open: the schedule is still asleep.
        await source.start()

        #expect(try database.readings().count == 3)
    }

    @Test func startWithTheGateClosedSendsNothing() async throws {
        let source = try await connected()
        advance(299)

        await source.start()

        #expect(paths.count == 2)
    }

    @Test func aNewLaunchStartsTheScheduleFromTheStoredConnection() async throws {
        _ = try await connected()
        advance(300)
        transport.queue(Recorded.graph)

        let relaunched = source()
        await relaunched.start()
        try await eventually { try self.database.readings().count == 3 }

        #expect(await relaunched.status.state == .working)
    }

    @Test func theBackgroundTaskIsAskedForAtTheGatesNextOpening() async throws {
        _ = try await connected()
        // The cycle that found the gate closed asked for it when the gate opens.
        #expect(scheduler.requests == [base + 300])
        transport.queue(Recorded.graph)

        try await nextOpening()

        #expect(scheduler.requests.last == now + 300)
    }

    @Test func theBackgroundTaskFetchesAndAsksAgain() async throws {
        let source = try await connected()
        advance(300)
        transport.queue(Recorded.graph)

        await source.backgroundRefresh()

        #expect(try database.readings().count == 3)
        #expect(scheduler.requests.last == now + 300)
    }

    /// A launch for the background task starts the schedule too, and either may claim the gate. The
    /// task's refresh ends only once the schedule's fetch has been stored.
    @Test func theBackgroundTaskEndsAfterAFetchTheScheduleHasInFlight() async throws {
        let source = try await connected()
        transport.hold()
        advance(300)
        sleeper.wake()
        try await eventually { self.paths.count == 3 }

        let background = Task { await source.backgroundRefresh() }
        try await settle()
        transport.release(Recorded.graph)
        await background.value

        #expect(try database.readings().count == 3)
        #expect(paths.count == 3)
    }

    // MARK: Failure (5.6)

    @Test func aFailedFetchKeepsTheReadingsAndTheLastSuccessAndTakesTheFailure() async throws {
        let source = try await connected()
        transport.queue(Recorded.graph)
        try await nextOpening()
        let success = now
        transport.queue("not json")

        try await nextOpening()

        #expect(try database.readings().count == 3)
        #expect(await source.status == SourceStatus(state: .notWorking(.unrecognised), lastReadingAt: Recorded.latest, lastSuccessAt: success))
    }

    @Test func afterAFailureTheNextScheduledFetchIsAttempted() async throws {
        let source = try await connected()
        // Nothing queued: the transport fails.
        try await nextOpening()
        #expect(await source.status.state == .notWorking(.unreachable))
        transport.queue(Recorded.graph)

        try await nextOpening()

        #expect(await source.status.state == .working)
        #expect(try database.readings().count == 3)
    }

    @Test func aRateSignalIsShownAndSlowsTheSchedule() async throws {
        let source = try await connected()
        transport.queue("", status: 429)

        try await nextOpening()

        #expect(await source.status.state == .notWorking(.tooFrequent))
        #expect(sleeper.sleeps.last == 900)
    }

    @Test func readingsThatCannotBeStoredAreNotASuccess() async throws {
        let source = try await connected()
        transport.queue(Recorded.graph(latest: nil, history: [Recorded.entry("7/10/2026 1:00:00 PM", "0")]))

        try await nextOpening()

        #expect(try database.readings().isEmpty)
        #expect(await source.status == SourceStatus(state: .notWorking(.unrecognised)))
    }

    @Test func credentialsThatCannotBeReadAreShownAndTriedAgain() async throws {
        let source = try await connected()
        credentials.unreadable = true

        try await nextOpening()

        #expect(await source.status.state == .notWorking(.credentialsUnavailable))
        // No slot was spent, so the schedule waits one interval and tries again.
        #expect(sleeper.sleeps.last == 300)
        credentials.unreadable = false
        transport.queue(Recorded.graph)
        try await nextOpening()
        #expect(await source.status.state == .working)
    }

    // MARK: Forced sign-in (5.4, 5.5, 5.7)

    @Test func afterA401TheSourceSignsInAgainAndAsksForReadingsOnlyAtTheNextOpening() async throws {
        let source = try await connected()
        transport.queue("", status: 401)
        transport.queue(Recorded.signIn(token: "new-token"))

        try await nextOpening()

        #expect(paths.suffix(2) == ["/llu/connections/patient-1/graph", "/llu/auth/login"])
        let body = try JSONDecoder().decode([String: String].self, from: try #require(transport.requests.last?.httpBody))
        #expect(body == ["email": "a@example.com", "password": "secret"])
        let session = try #require(try LibreLinkUpSession.read(from: credentials))
        #expect(session.token == "new-token")
        #expect(session.patientID == "patient-1")
        #expect(await source.status.state == .working)

        transport.queue(Recorded.graph)
        try await nextOpening()

        #expect(transport.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer new-token")
        #expect(try database.readings().count == 3)
    }

    @Test func aSecondForcedSignInWithinAnHourSlowsTheSchedule() async throws {
        _ = try await connected()
        for _ in 0..<2 {
            transport.queue("", status: 401)
            transport.queue(Recorded.signIn)
            try await nextOpening()
        }

        #expect(sleeper.sleeps.last == 900)
    }

    @Test func aRejectedSignInAgainDeletesTheSessionAndStopsFetching() async throws {
        let source = try await connected()
        transport.queue("", status: 401)
        transport.queue(Recorded.rejected)
        let sleeps = sleeper.sleeps.count
        advance(300)
        sleeper.wake()

        try await eventually { await source.status.state == .notWorking(.signInRejected) }

        #expect(stored(.libreLinkUpSession) == nil)
        // The email and password stay until the user enters them again.
        #expect(stored(.libreLinkUpEmail) == "a@example.com")
        let requests = transport.requests.count

        advance(900)
        await source.start()
        await source.backgroundRefresh()
        try await settle()

        #expect(transport.requests.count == requests)
        #expect(sleeper.sleeps.count == sleeps)
        #expect(scheduler.cancels >= 1)
    }

    @Test func aRejectedSignInStaysRejectedAtTheNextLaunch() async throws {
        let source = try await connected()
        transport.queue("", status: 401)
        transport.queue(Recorded.rejected)
        advance(300)
        sleeper.wake()
        try await eventually { await source.status.state == .notWorking(.signInRejected) }
        let requests = transport.requests.count

        let relaunched = self.source()
        advance(900)
        await relaunched.start()
        try await settle()

        #expect(await relaunched.status.state == .notWorking(.signInRejected))
        #expect(transport.requests.count == requests)
    }

    @Test func connectingAgainAfterARejectionFetchesAgain() async throws {
        let source = try await connected()
        transport.queue("", status: 401)
        transport.queue(Recorded.rejected)
        advance(300)
        sleeper.wake()
        try await eventually { await source.status.state == .notWorking(.signInRejected) }

        advance(300)
        transport.queue(Recorded.signIn)
        transport.queue(Recorded.connections(["patient-1"]))
        transport.queue(Recorded.graph)
        #expect(await source.connect(email: "a@example.com", password: "new") == nil)

        try await eventually { try self.database.readings().count == 3 }
        #expect(await source.status.state == .working)
    }

    @Test func aSignInAgainThatFailsAnotherWayKeepsTheSessionAndTriesLater() async throws {
        let source = try await connected()
        transport.queue("", status: 401)
        // Nothing queued for the sign-in: the transport fails.

        try await nextOpening()

        #expect(await source.status.state == .notWorking(.unreachable))
        #expect(stored(.libreLinkUpSession) != nil)
        #expect(sleeper.sleeps.last == 300)

        // The next opening signs in first, and asks for readings with the new session: the
        // refused one is not sent again, so this is still one forced sign-in.
        transport.queue(Recorded.signIn(token: "new-token"))
        transport.queue(Recorded.graph)
        try await nextOpening()

        #expect(paths.suffix(2) == ["/llu/auth/login", "/llu/connections/patient-1/graph"])
        #expect(transport.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer new-token")
        #expect(await source.status.state == .working)
        #expect(sleeper.sleeps.last == 300)
    }

    @Test func afterAWidgetsRequestWasRefusedTheAppSignsInAgainBeforeAskingForReadings() async throws {
        let source = try await connected()
        gate.recordForcedSignIn(now: now)
        transport.queue(Recorded.signIn(token: "new-token"))
        transport.queue(Recorded.graph)

        try await nextOpening()

        #expect(paths.suffix(2) == ["/llu/auth/login", "/llu/connections/patient-1/graph"])
        #expect(transport.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer new-token")
        #expect(!gate.needsSignIn)
        #expect(await source.status.state == .working)
        #expect(try database.readings().count == 3)
        #expect(sleeper.sleeps.last == 300)
    }

    // MARK: The widget-fetched file (11.5)

    @Test func theWidgetFetchedFileIsDrainedBeforeAFetch() async throws {
        _ = try await connected()
        transport.queue(Recorded.graph)
        try await nextOpening()
        // A widget then fetched 13:15; the app's next fetch returns that minute too, and 13:20.
        try widgetFetched.write([point(7.7, at: Recorded.latest + 300)], after: Recorded.latest)
        transport.queue(Recorded.graph(
            latest: Recorded.entry("7/10/2026 1:20:00 PM", "126"), history: [Recorded.entry("7/10/2026 1:15:00 PM", "108")]
        ))

        try await nextOpening()

        // The widget's point was stored first, so the fetched reading for its minute was refused.
        let readings = try database.readings()
        #expect(readings.map(\.value) == [5.5, 5.8, 6.0, 7.7, 7.0])
        #expect(readings.allSatisfy { $0.mark == "libreLinkUp" && $0.kind == "cgm" })
    }

    @Test func theWidgetFetchedFileIsDrainedAtAppOpenWithTheGateClosed() async throws {
        let source = try await connected()
        try widgetFetched.write([point(7.7, at: base - 60)], after: nil)

        await source.start()

        #expect(try database.readings().map(\.value) == [7.7])
        #expect(paths.count == 2)
        #expect(await source.status.lastReadingAt == base - 60)
        // The widgets write the file; the app leaves it for them to trim.
        #expect(widgetFetched.read().count == 1)
    }

    @Test func theWidgetFetchedFileIsDrainedInTheBackgroundTask() async throws {
        let source = try await connected()
        try widgetFetched.write([point(7.7, at: base - 60)], after: nil)

        await source.backgroundRefresh()

        #expect(try database.readings().map(\.value) == [7.7])
    }

    @Test func aDrainedPointIsNotStoredAgainAfterItIsDeleted() async throws {
        let source = try await connected()
        try widgetFetched.write([point(7.7, at: base - 60)], after: nil)
        await source.start()
        let seq = try #require(try database.readings().first?.seq)
        try database.delete([seq])

        await source.start()

        #expect(try database.readings().isEmpty)
    }

    /// The file still holds what was drained; draining it again with the exemption of a change of
    /// connection set must leave the exemption for the fetch, whose history fills the gap (Q25).
    @Test func aDrainedPointDoesNotSpendTheExemptionOfAChangeOfConnection() async throws {
        let source = try await connected()
        try widgetFetched.write([point(7.7, at: base - 60)], after: nil)
        await source.start()
        try database.exemptNextDelivery()

        await source.start()

        #expect(try database.state().exemptNextDelivery)
        #expect(try database.readings().map(\.value) == [7.7])
        // Nothing was delivered the second time, so nothing is logged as drained.
        #expect(database.lines.info("widget_drain") == ["event=widget_drain count=1"])
    }

    @Test func onlyTheWidgetFetchedPointsAfterTheDeliveredThroughTimeAreDrained() async throws {
        let source = try await connected()
        try widgetFetched.write([point(7.7, at: base - 120)], after: nil)
        await source.start()
        // A widget then fetched one more; the file keeps the one drained.
        try widgetFetched.write([point(8.1, at: base - 60)], after: nil)
        try database.exemptNextDelivery()

        await source.start()

        #expect(try database.readings().map(\.value) == [7.7, 8.1])
        #expect(try !database.state().exemptNextDelivery)
        #expect(database.lines.info("widget_drain") == ["event=widget_drain count=1", "event=widget_drain count=1"])
        database.lines.expectFieldsOnly()
    }

    // MARK: Not selected, and disconnect (3.4, 5.8)

    @Test func stopCancelsTheScheduleAndTheBackgroundRequestAndKeepsTheCredentials() async throws {
        let source = try await connected()
        GlucoseSettings(cgmConnection: .sensor).save(to: defaults)

        await source.stop()

        #expect(await source.status.state == .notSelected)
        #expect(scheduler.cancels >= 1)
        #expect(stored(.libreLinkUpEmail) == "a@example.com")
        #expect(stored(.libreLinkUpPassword) == "secret")
        #expect(stored(.libreLinkUpSession) != nil)
        try await eventually { self.sleeper.cancelled == 1 }

        // Not selected: nothing is requested and nothing read, whatever calls arrive.
        advance(900)
        try widgetFetched.write([point(7.7, at: base - 60)], after: nil)
        await source.start()
        await source.backgroundRefresh()
        try await settle()
        #expect(paths.count == 2)
        #expect(try database.readings().isEmpty)
    }

    @Test func selectedAgainTheSourceReadsWithTheKeptCredentials() async throws {
        let source = try await connected()
        GlucoseSettings(cgmConnection: .sensor).save(to: defaults)
        await source.stop()
        advance(300)
        transport.queue(Recorded.graph)

        GlucoseSettings(cgmConnection: .libreLinkUp).save(to: defaults)
        await source.start()

        try await eventually { try self.database.readings().count == 3 }
        #expect(await source.status.state == .working)
    }

    @Test func aFetchThatReturnsAfterStopIsNotRead() async throws {
        let source = try await connected()
        transport.hold()
        advance(300)
        sleeper.wake()
        try await eventually { self.paths.count == 3 }

        await source.stop()
        transport.release(Recorded.graph)
        try await settle()

        #expect(try database.readings().isEmpty)
    }

    @Test func disconnectDeletesTheCredentialsTheWidgetFetchedFileAndSlowModeAndKeepsEveryReading() async throws {
        let source = try await connected()
        transport.queue(Recorded.graph)
        try await nextOpening()
        try widgetFetched.write([point(7.7, at: Recorded.latest + 600)], after: nil)
        gate.recordTooFrequent()

        await source.disconnect()

        #expect(stored(.libreLinkUpEmail) == nil)
        #expect(stored(.libreLinkUpPassword) == nil)
        #expect(stored(.libreLinkUpSession) == nil)
        #expect(widgetFetched.read().isEmpty)
        #expect(gate.nextOpening(now: now) == now + 300)
        #expect(try database.readings().count == 3)
        #expect(await source.status == SourceStatus(state: .notConnected))
        #expect(!SourceStatusStore(.libreLinkUp, defaults: defaults).connected)
        #expect(scheduler.cancels >= 1)

        advance(900)
        await source.start()
        try await settle()
        #expect(paths.filter { $0.hasSuffix("/graph") }.count == 1)
    }

    // MARK: Failures and status

    @Test func eachLibreLinkUpErrorMapsToItsSourceFailure() {
        let expected: [LibreLinkUpError: SourceFailure] = [
            .unrecognised: .unrecognised, .signInRejected: .signInRejected, .accountStepPending: .accountStepPending,
            .followsNoOne: .followsNoOne, .followsSeveral: .followsSeveral, .tooFrequent: .tooFrequent,
            .updateRequired: .updateRequired, .unreachable: .unreachable, .credentialsUnavailable: .credentialsUnavailable,
            .forcedSignIn: .signInRejected,
        ]

        for error in LibreLinkUpError.allCases {
            #expect(LibreLinkUpSource.failure(error) == expected[error])
        }
    }

    @Test func theStatusIsKeptForTheNextLaunchAndPublished() async throws {
        let source = try await connected()
        transport.queue(Recorded.graph)
        try await nextOpening()
        let expected = SourceStatus(state: .working, lastReadingAt: Recorded.latest, lastSuccessAt: now)

        #expect(SourceStatusStore(.libreLinkUp, defaults: defaults).status == expected)
        var statuses = source.statuses.makeAsyncIterator()
        #expect(await statuses.next() == expected)
        #expect(await self.source().status == expected)
    }
}

// MARK: - Fakes

final class FakeScheduler: RefreshScheduler {
    private let state = Mutex((requests: [Date](), cancels: 0))

    /// The earliest date of every request, in order.
    var requests: [Date] { state.withLock { $0.requests } }
    var cancels: Int { state.withLock { $0.cancels } }

    func schedule(earliest: Date) {
        state.withLock { $0.requests.append(earliest) }
    }

    func cancel() {
        state.withLock { $0.cancels += 1 }
    }
}

/// A sleep that lasts until the test wakes it.
final class Sleeper: Sendable {
    private struct State {
        var sleeps: [TimeInterval] = []
        var waiting: [AsyncStream<Void>.Continuation] = []
        var cancelled = 0
    }

    private let state = Mutex(State())

    /// How long each sleep was asked to last, in order.
    var sleeps: [TimeInterval] { state.withLock { $0.sleeps } }
    /// How many sleeps ended because their task was cancelled.
    var cancelled: Int { state.withLock { $0.cancelled } }

    func sleep(_ seconds: TimeInterval) async throws {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        state.withLock {
            $0.sleeps.append(seconds)
            $0.waiting.append(continuation)
        }
        for await _ in stream { return }
        state.withLock { $0.cancelled += 1 }
        throw CancellationError()
    }

    /// Ends the latest sleep.
    func wake() {
        _ = state.withLock { $0.waiting.last }?.yield()
    }
}

/// A transport that answers each request with the next queued response and keeps what was sent.
/// With nothing queued a request fails, as with no network.
final class StubTransport: LibreLinkUpTransport {
    private struct State {
        var answers: [(status: Int, body: String)] = []
        var requests: [URLRequest] = []
        var holding = false
        var held: CheckedContinuation<(status: Int, body: String), Never>?
    }

    private let state = Mutex(State())

    var requests: [URLRequest] { state.withLock { $0.requests } }

    func queue(_ body: String, status: Int = 200) {
        state.withLock { $0.answers.append((status, body)) }
    }

    /// Makes the next request wait for `release`.
    func hold() {
        state.withLock { $0.holding = true }
    }

    func release(_ body: String) {
        state.withLock { state in
            state.holding = false
            let held = state.held
            state.held = nil
            return held
        }?.resume(returning: (200, body))
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let holding = state.withLock { state in
            state.requests.append(request)
            return state.holding
        }
        let answer: (status: Int, body: String)?
        if holding {
            answer = await withCheckedContinuation { continuation in state.withLock { $0.held = continuation } }
        } else {
            answer = state.withLock { $0.answers.isEmpty ? nil : $0.answers.removeFirst() }
        }
        guard let answer, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: nil) else {
            throw URLError(.notConnectedToInternet)
        }
        return (Data(answer.body.utf8), response)
    }
}

/// Responses in the form of the `research` branch (docs/agent-notes/librelinkup-api.md there).
enum Recorded {
    /// The time of the latest measurement in `graph`.
    static let latest = Date(timeIntervalSince1970: 1_783_689_000)
    static let signIn = signIn(token: "jwt-token")
    static let rejected = """
        { "status": 2, "error": { "message": "notAuthenticated" } }
        """
    static let accountStep = """
        { "status": 4, "data": { "step": { "type": "tou" } } }
        """
    /// 13:00 and 13:05 in the history and 13:10 as the latest, UTC on 10 July 2026.
    static let graph = graph(
        latest: entry("7/10/2026 1:10:00 PM", "108"),
        history: [entry("7/10/2026 1:00:00 PM", "100"), entry("7/10/2026 1:05:00 PM", "104")]
    )

    static func signIn(token: String) -> String {
        """
        { "status": 0, "data": { "user": { "id": "user-1234" }, "authTicket": { "token": "\(token)", "expires": 1795000000, "duration": 15552000000 } } }
        """
    }

    static func connections(_ patients: [String]) -> String {
        """
        { "status": 0, "data": [\(patients.map { "{ \"patientId\": \"\($0)\" }" }.joined(separator: ","))] }
        """
    }

    static func entry(_ timestamp: String, _ value: String) -> String {
        """
        { "FactoryTimestamp": "\(timestamp)", "Timestamp": "\(timestamp)", "ValueInMgPerDl": \(value), "Value": 6.0, "GlucoseUnits": 0 }
        """
    }

    static func graph(latest: String?, history: [String]) -> String {
        """
        { "status": 0, "data": { "connection": { "patientId": "patient-1", "glucoseMeasurement": \(latest ?? "null") }, "graphData": [\(history.joined(separator: ","))] } }
        """
    }
}
