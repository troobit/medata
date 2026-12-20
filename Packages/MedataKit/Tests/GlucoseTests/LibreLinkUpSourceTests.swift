import Foundation
@testable import Glucose
import LibreLinkUp
import Platform
import Synchronization
import Testing
import WidgetShared

/// `LibreLinkUpSource` through a stub transport, with a clock that moves only when the test lets
/// the foreground task's sleep end (glucose 3.2, 3.4, 5.1–5.8, 7.2, 11.5).
final class LibreLinkUpSourceTests {
    private let db: GlucoseDatabase
    private let suite = "LibreLinkUpSourceTests-\(UUID())"
    private let defaults: UserDefaults
    private let directory = FileManager.default.temporaryDirectory.appending(path: "LibreLinkUpSourceTests-\(UUID())", directoryHint: .isDirectory)
    private let server = StubLibreLinkUp()
    private let credentials = LockableCredentials()
    private let scheduler = FakeScheduler()
    /// The first fetch is at `start`; the readings are in the hour before.
    private let time = ManualTime(at(60))
    private let start = at(60)
    private var gate: RequestGate { RequestGate(directory: directory) }
    private var widgetFetched: WidgetFetchedStore { WidgetFetchedStore(directory: directory) }

    init() throws {
        db = try GlucoseDatabase()
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        time.end()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeSource() -> LibreLinkUpSource {
        // `UserDefaults` is thread-safe but not declared `Sendable`.
        nonisolated(unsafe) let defaults = defaults
        let time = time
        return LibreLinkUpSource(
            client: LibreLinkUpClient(transport: server), directory: directory, ingestor: db.ingestor, scheduler: scheduler,
            credentials: credentials, defaults: defaults, now: { time.now }, sleep: { try await time.sleep(until: $0) }, log: db.lines.log
        )
    }

    /// The readings of the first fetch: two history entries and the latest measurement.
    private let firstGraph = Server.graph([(at(0), 100), (at(15), 104)], latest: (at(20), 108))

    /// A source started as the `cgm` connection and connected; its first fetch, at `start`, has
    /// been answered with `firstFetch`, or `firstGraph`.
    private func connectedSource(firstFetch: Reply? = nil) async throws -> LibreLinkUpSource {
        server.reply(Server.signedIn())
        server.reply(Server.connections(1))
        server.reply(firstFetch ?? Reply(status: 200, body: firstGraph))
        let source = makeSource()
        await source.start()
        try await source.connect(email: "a@example.com", password: "secret")
        return source
    }

    private func storedSession() throws -> LibreLinkUpSession? {
        try LibreLinkUpSession.load(from: credentials)
    }

    // MARK: Connect (5.1, 5.2, 5.5, 7.2)

    @Test func connectSignsInThenFindsThePersonAndMakesNoReadingsRequest() async throws {
        // A widget has just fetched, so the gate is closed.
        #expect(gate.claim(now: start.addingTimeInterval(-60)))
        server.reply(Server.signedIn())
        server.reply(Server.connections(1))
        let source = makeSource()
        await source.start()

        try await source.connect(email: "a@example.com", password: "secret")

        #expect(server.paths == ["/llu/auth/login", "/llu/connections"])
        #expect(try credentials.get(.libreLinkUpEmail) == "a@example.com")
        #expect(try credentials.get(.libreLinkUpPassword) == "secret")
        let session = try #require(try storedSession())
        #expect(session.patientID == "patient-1")
        #expect(session.auth.token == "token-1")
        #expect(await source.status.state == .working)
        #expect(SourceDefaults(.libreLinkUp, defaults: defaults).connected)
    }

    @Test func connectingClearsSlowModeAndExemptsTheNextDelivery() async throws {
        gate.recordTooFrequent()
        #expect(gate.claim(now: start.addingTimeInterval(-60)))
        server.reply(Server.signedIn())
        server.reply(Server.connections(1))
        let source = makeSource()
        await source.start()

        try await source.connect(email: "a@example.com", password: "secret")

        #expect(gate.nextOpening(now: start) == start.addingTimeInterval(240))
        #expect(try db.isExempt())
    }

    @Test(arguments: [
        ([#"{"status":2,"error":{"message":"notAuthenticated"}}"#], SourceFailure.signInRejected),
        ([#"{"status":4,"data":{"step":{"type":"tou","componentName":"AcceptDocument"}}}"#], .accountStepPending),
        ([Server.signedIn(), Server.connections(0)], .followsNoOne),
        ([Server.signedIn(), Server.connections(2)], .followsSeveral),
        ([Server.signedIn(), #"{"status":0,"data":{"wrong":true}}"#], .unrecognised),
    ])
    func onAnyFailureConnectingStoresNothingAndSaysWhich(_ replies: [String], _ failure: SourceFailure) async throws {
        replies.forEach { server.reply($0) }
        let source = makeSource()
        await source.start()

        await #expect(throws: failure) { try await source.connect(email: "a@example.com", password: "secret") }

        #expect(credentials.isEmpty)
        #expect(await source.status.state == .notConnected)
        #expect(!SourceDefaults(.libreLinkUp, defaults: defaults).connected)
        #expect(!server.paths.contains { $0.hasSuffix("/graph") })
    }

    @Test func aConnectionThatCannotBeReachedStoresNothing() async throws {
        server.fail(URLError(.notConnectedToInternet))
        let source = makeSource()
        await source.start()

        await #expect(throws: SourceFailure.unreachable) { try await source.connect(email: "a@example.com", password: "secret") }

        #expect(credentials.isEmpty)
        #expect(await source.status.state == .notConnected)
    }

    @Test func credentialsThatCannotBeStoredLeaveNothingStored() async throws {
        server.reply(Server.signedIn())
        server.reply(Server.connections(1))
        credentials.failWrites(after: 1)
        let source = makeSource()
        await source.start()

        await #expect(throws: SourceFailure.credentialsUnavailable) { try await source.connect(email: "a@example.com", password: "secret") }

        #expect(credentials.isEmpty)
        #expect(await source.status.state == .notConnected)
    }

    // MARK: Fetch (5.3, 5.6)

    @Test func aFetchPassesItsPointsToIngestAsOneLibreLinkUpDeliveryOfCgmReadings() async throws {
        let source = try await connectedSource()

        let readings = try db.readings()
        #expect(readings.map(\.time) == [at(0), at(15), at(20)])
        #expect(readings.map(\.value) == [100, 104, 108].map { GlucoseRules.mmol(fromMgPerDl: $0) })
        #expect(readings.allSatisfy { $0.kind == "cgm" && $0.mark == "libreLinkUp" })
        let status = await source.status
        #expect(status.state == .working)
        #expect(status.lastReadingAt == at(20))
        #expect(status.lastSuccessAt == start)
    }

    @Test func theForegroundTaskFetchesAgainAtTheGatesNextOpening() async throws {
        let source = try await connectedSource()
        try await until { self.time.requested == [self.start.addingTimeInterval(300)] }

        server.reply(Server.graph([(at(15), 104), (at(20), 108)], latest: (at(25), 110)))
        time.allow()

        try await until { await source.status.lastSuccessAt == self.start.addingTimeInterval(300) }
        #expect(try db.readings().map(\.time) == [at(0), at(15), at(20), at(25)])
    }

    @Test func aFailedFetchKeepsTheReadingsAndTheLastSuccessAndTheNextFetchIsAttempted() async throws {
        let source = try await connectedSource()
        server.fail(URLError(.timedOut))
        time.allow()

        try await until { await source.status.state == .notWorking(.unreachable) }
        #expect(await source.status.lastSuccessAt == start)
        #expect(try db.readings().count == 3)

        try await until { self.time.requested.count == 2 }
        #expect(time.requested.last == start.addingTimeInterval(600))
        server.reply(Server.graph([(at(20), 108)], latest: (at(25), 110)))
        time.allow()

        try await until { await source.status.state == .working }
        #expect(await source.status.lastSuccessAt == start.addingTimeInterval(600))
        #expect(try db.readings().count == 4)
    }

    @Test(arguments: [
        (Reply(status: 429, body: ""), SourceFailure.tooFrequent),
        (Reply(status: 403, body: #"{"status":920,"data":{"minimumVersion":"9.0.0"}}"#), .updateRequired),
        (Reply(status: 500, body: ""), .unrecognised),
        (Reply(status: 200, body: Server.graph([], latest: nil).replacingOccurrences(of: "graphData", with: "other")), .unrecognised),
    ])
    func eachFetchFailureIsShownAsItsSourceFailure(_ reply: Reply, _ failure: SourceFailure) async throws {
        let source = try await connectedSource(firstFetch: reply)

        #expect(await source.status.state == .notWorking(failure))
        #expect(await source.status.lastSuccessAt == nil)
        #expect(try db.readings().isEmpty)
    }

    @Test func aSessionThatCannotBeReadIsCredentialsUnavailable() async throws {
        let source = try await connectedSource()
        credentials.lock()
        try await until { self.time.requested.count == 1 }
        time.allow()

        try await until { await source.status.state == .notWorking(.credentialsUnavailable) }
        #expect(server.paths.count == 3)
    }

    @Test func eachFetchAsksForTheBackgroundRefreshAtTheGatesNextOpening() async throws {
        _ = try await connectedSource()

        #expect(scheduler.scheduled.last == start.addingTimeInterval(300))
    }

    @Test func aRelaunchShowsTheLastReadingAndTheLastSuccessAtOnce() async throws {
        _ = try await connectedSource()

        let relaunched = makeSource()
        await relaunched.start()

        let status = await relaunched.status
        #expect(status.lastReadingAt == at(20))
        #expect(status.lastSuccessAt == start)
    }

    // MARK: Forced sign-in (5.4, 5.5, 5.7)

    @Test func after401TheSourceSignsInAgainAndRequestsReadingsOnlyAtTheNextOpening() async throws {
        let source = try await connectedSource()
        server.reply(Reply(status: 401, body: #"{"message":"Unauthorized"}"#))
        server.reply(Server.signedIn(token: "token-2"))
        time.allow()

        try await until { self.time.requested.count == 2 }
        #expect(server.paths.suffix(2) == ["/llu/connections/patient-1/graph", "/llu/auth/login"])
        #expect(try storedSession()?.auth.token == "token-2")
        #expect(try storedSession()?.patientID == "patient-1")
        #expect(time.requested.last == start.addingTimeInterval(600))
        #expect(await source.status.state == .working)

        server.reply(Server.graph([(at(20), 108)], latest: (at(25), 110)))
        time.allow()
        try await until { self.server.paths.count == 6 }
        #expect(server.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer token-2")
    }

    @Test func aRejectedSignInAgainDeletesTheSessionAndStopsFetchingUntilConnectedAgain() async throws {
        let source = try await connectedSource()
        server.reply(Reply(status: 401, body: #"{"message":"Unauthorized"}"#))
        server.reply(#"{"status":2,"error":{"message":"notAuthenticated"}}"#)
        time.allow()

        try await until { await source.status.state == .notWorking(.signInRejected) }
        #expect(try storedSession() == nil)
        #expect(scheduler.cancels >= 1)

        // The foreground task has ended, and an app open fetches nothing.
        await source.start()
        try await Task.sleep(for: .milliseconds(100))
        #expect(time.requested.count == 1)
        #expect(server.paths.count == 5)
        #expect(await source.status.state == .notWorking(.signInRejected))

        server.reply(Server.signedIn(token: "token-3"))
        server.reply(Server.connections(1))
        try await source.connect(email: "a@example.com", password: "new secret")
        #expect(await source.status.state == .working)
        #expect(try storedSession()?.auth.token == "token-3")
    }

    @Test func aConnectedSourceWithNoSessionIsShownAsRejectedAndSendsNothing() async throws {
        let source = try await connectedSource()
        try credentials.delete(.libreLinkUpSession)
        time.allow()

        try await until { await source.status.state == .notWorking(.signInRejected) }
        #expect(server.paths.count == 3)
    }

    // MARK: Log lines (task 19)

    /// The day's count of background fetches is read on the phone from these lines.
    @Test func eachFetchLogsTheAppsClaimThenItsTriggerAndResult() async throws {
        let source = try await connectedSource()
        try await until { self.time.requested == [self.start.addingTimeInterval(300)] }

        server.fail(URLError(.timedOut))
        time.allow()
        try await until { await source.status.state == .notWorking(.unreachable) }
        await source.start(.backgroundTask)

        #expect(db.lines.info("gate_claim") == [
            "event=gate_claim code=app flag=true", "event=gate_claim code=app flag=true", "event=gate_claim code=app flag=false",
        ])
        #expect(db.lines.info("librelinkup_fetch") == [
            "event=librelinkup_fetch code=connect code=fetched",
            "event=librelinkup_fetch code=foreground code=unreachable",
            "event=librelinkup_fetch code=backgroundTask code=refused",
        ])
        db.lines.expectLogFieldsOnly()
    }

    @Test func aDrainOfTheWidgetFetchedFileLogsHowManyPointsItStored() async throws {
        let source = try await connectedSource()
        try widgetFetched.write([cgm(at(23), 6.1), cgm(at(24), 6.2)], deliveredThrough: at(20))

        await source.start()

        #expect(db.lines.info("widget_fetched_drained") == ["event=widget_fetched_drained count=2"])
        #expect(db.lines.info("ingest_stored").last == "event=ingest_stored code=libreLinkUp count=2")
        db.lines.expectLogFieldsOnly()
    }

    // MARK: The widget-fetched file (11.5)

    @Test func theWidgetFetchedFileIsDrainedBeforeAFetch() async throws {
        let source = try await connectedSource()
        // LibreLinkUp's history holds a reading every 15 minutes; the widget fetched the latest at 23.
        try widgetFetched.write([cgm(at(23), 6.1)], deliveredThrough: at(20))
        server.reply(Server.graph([(at(15), 104), (at(20), 108)], latest: (at(25), 110)))
        time.allow()

        try await until { await source.status.lastSuccessAt == self.start.addingTimeInterval(300) }
        #expect(try db.readings().map(\.time) == [at(0), at(15), at(20), at(23), at(25)])
    }

    @Test func theWidgetFetchedFileIsDrainedAtAppOpenWithTheGateClosed() async throws {
        let source = try await connectedSource()
        try widgetFetched.write([cgm(at(23), 6.1)], deliveredThrough: at(20))

        await source.start()

        let readings = try db.readings()
        #expect(readings.map(\.time) == [at(0), at(15), at(20), at(23)])
        #expect(readings.last?.mark == "libreLinkUp")
        #expect(server.paths.count == 3)
        #expect(await source.status.lastReadingAt == at(23))
    }

    @Test func aPointAlreadyDrainedIsNotDeliveredAgainSoTheExemptionWaitsForTheFetch() async throws {
        let source = try await connectedSource()
        try widgetFetched.write([cgm(at(23), 6.1)], deliveredThrough: at(20))
        await source.start()
        // The user selects the sensor and then LibreLinkUp again.
        await source.stop()
        try db.ingestor.exemptNextDelivery()

        await source.start()

        #expect(try db.isExempt())
        #expect(try db.readings().count == 4)
    }

    // MARK: Stop and disconnect (3.4, 5.8)

    @Test func stopCancelsTheForegroundTaskAndTheBackgroundRequestAndKeepsTheCredentials() async throws {
        let source = try await connectedSource()
        try await until { self.time.requested.count == 1 }

        await source.stop()
        time.allow(3)
        try await Task.sleep(for: .milliseconds(100))

        #expect(server.paths.count == 3)
        #expect(scheduler.cancels == 1)
        #expect(await source.status.state == .notSelected)
        #expect(await source.status.lastSuccessAt == start)
        #expect(credentials.keys == [.libreLinkUpEmail, .libreLinkUpPassword, .libreLinkUpSession])
    }

    @Test func aConnectedSourceNotStartedIsNotSelected() async throws {
        _ = try await connectedSource()

        let other = makeSource()

        #expect(await other.status.state == .notSelected)
    }

    @Test func disconnectDeletesTheCredentialsTheWidgetFileAndSlowModeAndKeepsEveryReading() async throws {
        let source = try await connectedSource()
        try widgetFetched.write([cgm(at(23), 6.1)], deliveredThrough: at(20))
        gate.recordTooFrequent()

        await source.disconnect()

        #expect(credentials.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: SharedContainer.widgetFetched).path(percentEncoded: false)))
        #expect(gate.nextOpening(now: start) == start.addingTimeInterval(300))
        #expect(try db.readings().count == 3)
        #expect(await source.status.state == .notConnected)
        #expect(scheduler.cancels == 1)
        #expect(!SourceDefaults(.libreLinkUp, defaults: defaults).connected)
    }

    @Test func aDisconnectedSourceStartedMakesNoRequest() async throws {
        let source = try await connectedSource()
        await source.disconnect()

        await source.start()
        time.allow(3)
        try await Task.sleep(for: .milliseconds(100))

        #expect(server.paths.count == 3)
        #expect(await source.status.state == .notConnected)
    }
}

// MARK: Doubles

/// LibreLinkUp's responses, in the form the `research` branch records.
enum Server {
    static func signedIn(token: String = "token-1") -> String {
        #"""
        {"status":0,"data":{"user":{"id":"user-1"},"authTicket":{"token":"\#(token)","expires":1900000000,"duration":15552000000}}}
        """#
    }

    static func connections(_ count: Int) -> String {
        let people = (0..<count).map { #"{"patientId":"patient-\#($0 + 1)"}"# }
        return #"{"status":0,"data":[\#(people.joined(separator: ","))]}"#
    }

    /// `history` as graph entries and `latest` as the connection's measurement, in mg/dL.
    static func graph(_ history: [(Date, Int)], latest: (Date, Int)?) -> String {
        let entries = history.map { entry($0.0, $0.1) }.joined(separator: ",")
        let measurement = latest.map { #","glucoseMeasurement":\#(entry($0.0, $0.1))"# } ?? ""
        return #"{"status":0,"data":{"connection":{"patientId":"patient-1"\#(measurement)},"graphData":[\#(entries)]}}"#
    }

    private static func entry(_ time: Date, _ mgPerDl: Int) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "M/d/yyyy h:mm:ss a"
        return #"{"FactoryTimestamp":"\#(format.string(from: time))","ValueInMgPerDl":\#(mgPerDl)}"#
    }
}

struct Reply: Sendable, CustomTestStringConvertible {
    let status: Int
    let body: String

    var testDescription: String { "\(status) \(body.prefix(40))" }
}

/// Answers each request with the next reply queued and records the requests. A request with no
/// reply queued is an issue: the source sent one it should not have.
final class StubLibreLinkUp: LibreLinkUpTransport {
    private struct State {
        var replies: [Result<Reply, URLError>] = []
        var requests: [URLRequest] = []
    }

    private let state = Mutex(State())

    var requests: [URLRequest] { state.withLock { $0.requests } }
    var paths: [String] { requests.map { $0.url?.path() ?? "" } }

    func reply(_ body: String, status: Int = 200) {
        reply(Reply(status: status, body: body))
    }

    func reply(_ reply: Reply) {
        state.withLock { $0.replies.append(.success(reply)) }
    }

    func fail(_ error: URLError) {
        state.withLock { $0.replies.append(.failure(error)) }
    }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let next = state.withLock { state in
            state.requests.append(request)
            return state.replies.isEmpty ? nil : state.replies.removeFirst()
        }
        let reply = try #require(next, "No reply queued for \(request.url?.path() ?? "")").get()
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (Data(reply.body.utf8), response)
    }
}

/// Credentials in memory that can be made unreadable, as the Keychain before the first unlock.
final class LockableCredentials: CredentialStore {
    private struct State {
        var secrets: [CredentialKey: String] = [:]
        var locked = false
        /// Writes allowed before they fail; nil for no limit.
        var writesLeft: Int?
    }

    private struct Locked: Error {}

    private let state = Mutex(State())

    var keys: Set<CredentialKey> { state.withLock { Set($0.secrets.keys) } }
    var isEmpty: Bool { keys.isEmpty }

    func lock() {
        state.withLock { $0.locked = true }
    }

    func failWrites(after count: Int) {
        state.withLock { $0.writesLeft = count }
    }

    func set(_ secret: String, for key: CredentialKey) throws {
        try state.withLock { state in
            if let left = state.writesLeft {
                guard left > 0 else { throw Locked() }
                state.writesLeft = left - 1
            }
            guard !state.locked else { throw Locked() }
            state.secrets[key] = secret
        }
    }

    func get(_ key: CredentialKey) throws -> String? {
        try state.withLock { state in
            guard !state.locked else { throw Locked() }
            return state.secrets[key]
        }
    }

    func delete(_ key: CredentialKey) throws {
        try state.withLock { state in
            guard !state.locked else { throw Locked() }
            state.secrets.removeValue(forKey: key)
        }
    }
}

final class FakeScheduler: RefreshScheduler {
    private struct State {
        var scheduled: [Date] = []
        var cancels = 0
    }

    private let state = Mutex(State())

    var scheduled: [Date] { state.withLock { $0.scheduled } }
    var cancels: Int { state.withLock { $0.cancels } }

    func schedule(earliest: Date) {
        state.withLock { $0.scheduled.append(earliest) }
    }

    func cancel() {
        state.withLock { $0.cancels += 1 }
    }
}

/// The source's clock. It moves only when the test lets a sleep end, and then to the time the
/// sleep asked for.
final class ManualTime: Sendable {
    private struct State {
        var now: Date
        var requested: [Date] = []
        var allowed = 0
        var ended = false
    }

    private let state: Mutex<State>

    init(_ now: Date) {
        state = Mutex(State(now: now))
    }

    var now: Date { state.withLock { $0.now } }
    /// The time each sleep asked to wake at, in order.
    var requested: [Date] { state.withLock { $0.requested } }

    /// Lets the next `count` sleeps end.
    func allow(_ count: Int = 1) {
        state.withLock { $0.allowed += count }
    }

    /// Moves the clock on by `seconds`, ending no sleep.
    func advance(by seconds: TimeInterval) {
        state.withLock { $0.now.addTimeInterval(seconds) }
    }

    /// Ends every sleep as cancelled, at the end of a test.
    func end() {
        state.withLock { $0.ended = true }
    }

    func sleep(until date: Date) async throws {
        state.withLock { $0.requested.append(date) }
        while true {
            let woke = try state.withLock { state in
                if state.ended { throw CancellationError() }
                guard state.allowed > 0 else { return false }
                state.allowed -= 1
                state.now = max(state.now, date)
                return true
            }
            if woke { return }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
