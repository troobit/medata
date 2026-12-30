import Foundation
import Platform
import Testing
import WidgetShared
@testable import LibreLinkUp

/// One readings request under the gate (glucose 5.3, 5.4, 11.5).
struct LibreLinkUpFetcherTests {
    private let directory: TemporaryDirectory
    private let transport = StubTransport()
    private let credentials = MemoryCredentials()
    private let clock = TestClock()
    private let gate: RequestGate
    private let fetcher: LibreLinkUpFetcher
    private let lines = LogLines()

    init() throws {
        directory = try TemporaryDirectory()
        gate = RequestGate(directory: directory.url)
        fetcher = LibreLinkUpFetcher(client: LibreLinkUpClient(transport: transport), gate: gate, credentials: credentials, log: lines.log) {
            [clock] in clock.now
        }
        try session.save(to: credentials)
    }

    private func error() async -> LibreLinkUpError? {
        do {
            _ = try await fetcher.fetch(.foreground)
            return nil
        } catch {
            return error
        }
    }

    @Test func withTheGateOpenOneGraphRequestIsSentWithTheStoredSession() async throws {
        transport.queue(Recorded.graph)

        let points = try #require(try await fetcher.fetch(.foreground))

        #expect(points.map(\.mmol) == [5.5, 5.8, 6.0])
        #expect(transport.requests.count == 1)
        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://api-eu2.libreview.io/llu/connections/patient-1/graph")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer jwt-token")
    }

    @Test func withTheGateRefusingNoRequestIsSent() async throws {
        #expect(gate.claim(now: clock.now))
        clock.advance(299)

        #expect(try await fetcher.fetch(.foreground) == nil)
        #expect(transport.requests.isEmpty)
    }

    @Test func aFetchSpendsTheSlot() async throws {
        transport.queue(Recorded.graph)
        _ = try await fetcher.fetch(.foreground)

        clock.advance(299)
        #expect(try await fetcher.fetch(.foreground) == nil)
        clock.advance(1)
        transport.queue(Recorded.graph)
        #expect(try await fetcher.fetch(.foreground) != nil)
        #expect(transport.requests.count == 2)
    }

    @Test func withNoSessionStoredNoRequestIsSentAndNoSlotIsSpent() async throws {
        try credentials.delete(.libreLinkUpSession)

        #expect(try await fetcher.fetch(.foreground) == nil)

        #expect(transport.requests.isEmpty)
        #expect(gate.claim(now: clock.now))
    }

    @Test func aSessionThatCannotBeReadSendsNoRequest() async {
        credentials.unreadable = true

        #expect(await error() == .credentialsUnavailable)
        #expect(transport.requests.isEmpty)
    }

    @Test func unauthorisedIsRecordedAsAForcedSignInAndNoSecondRequestIsSent() async throws {
        transport.queue("", status: 401)
        #expect(await error() == .forcedSignIn)
        #expect(transport.requests.count == 1)

        #expect(gate.needsSignIn)
    }

    @Test func afterARefusedSessionNoRequestIsSentUntilTheAppHasSignedInAgain() async throws {
        transport.queue("", status: 401)
        #expect(await error() == .forcedSignIn)

        clock.advance(300)
        #expect(try await fetcher.fetch(.widget) == nil)
        #expect(transport.requests.count == 1)
        // No slot was spent, and one refusal is one forced sign-in: the interval is still 300 s.
        #expect(gate.nextOpening(now: clock.now) == clock.now)

        gate.recordSignedIn()
        transport.queue(Recorded.graph)
        #expect(try await fetcher.fetch(.foreground) != nil)
        #expect(gate.nextOpening(now: clock.now) == clock.now + 300)
    }

    @Test func aRateSignalIsRecordedAndNoSecondRequestIsSent() async {
        transport.queue("", status: 429)

        #expect(await error() == .tooFrequent)

        #expect(transport.requests.count == 1)
        #expect(gate.nextOpening(now: clock.now) == clock.now + 900)
    }

    @Test func anotherFailureLeavesTheIntervalAsItWas() async {
        transport.queue(failure: URLError(.notConnectedToInternet))

        #expect(await error() == .unreachable)

        #expect(gate.nextOpening(now: clock.now) == clock.now + 300)
    }

    // MARK: What is logged (task 19)

    @Test func aGrantedClaimAndTheRequestSentAreALineEach() async throws {
        transport.queue(Recorded.graph)
        _ = try await fetcher.fetch(.backgroundTask)
        clock.advance(300)
        transport.queue("", status: 429)
        _ = await error()

        #expect(lines.info("gate_claim") == ["event=gate_claim flag=true code=app", "event=gate_claim flag=true code=app"])
        #expect(lines.info("libre_fetch") == [
            "event=libre_fetch code=app code=background_task code=ok", "event=libre_fetch code=app code=foreground code=tooFrequent",
        ])
        lines.expectFieldsOnly()
    }

    @Test func aRefusedClaimIsALineAndNoRequestIsLogged() async throws {
        #expect(gate.claim(now: clock.now))

        _ = try await fetcher.fetch(.widget)

        #expect(lines.info("gate_claim") == ["event=gate_claim flag=false code=widget"])
        #expect(lines.info("libre_fetch").isEmpty)
    }

    @Test func withNoSessionOrASignInNeededNothingIsLogged() async throws {
        gate.recordForcedSignIn(now: clock.now)
        _ = try await fetcher.fetch(.widget)
        gate.recordSignedIn()
        try credentials.delete(.libreLinkUpSession)
        _ = try await fetcher.fetch(.widget)

        #expect(lines.all.isEmpty)
    }
}

/// The widget-fetched file (glucose 11.5, 7.5).
struct WidgetFetchedStoreTests {
    private let directory: TemporaryDirectory
    private let store: WidgetFetchedStore

    init() throws {
        directory = try TemporaryDirectory()
        store = WidgetFetchedStore(directory: directory.url)
    }

    private func point(_ mmol: Double, at time: Date) -> GlucosePoint {
        GlucosePoint(time: time, mmol: mmol, provenance: .cgm, seq: nil)
    }

    @Test func noFileReadsAsNoPoints() {
        #expect(store.read().isEmpty)
    }

    @Test func theFileReadsBackEqual() throws {
        let points = [point(5.5, at: base + 0.25), point(5.8, at: base + 300), point(6.0, at: base + 600)]

        try store.write(points, after: nil)

        #expect(store.read() == points)
        #expect(FileManager.default.fileExists(atPath: SharedContainer.widgetFetched(in: directory.url).path(percentEncoded: false)))
    }

    @Test func everyWrittenPointIsTimedAfterTheLatestDeletion() throws {
        try store.write([point(5.5, at: base), point(5.8, at: base + 300), point(6.0, at: base + 600)], after: base + 300)

        #expect(store.read() == [point(6.0, at: base + 600)])
    }

    @Test func pointsAtOrBeforeALaterDeletionAreLeftOutAtTheNextWrite() throws {
        try store.write([point(5.5, at: base), point(5.8, at: base + 300)], after: nil)

        try store.write([point(6.0, at: base + 600)], after: base + 300)

        #expect(store.read() == [point(6.0, at: base + 600)])
    }

    @Test func otherPointsStayAtTheNextWrite() throws {
        try store.write([point(5.5, at: base + 60), point(5.8, at: base + 300)], after: base)

        // The second fetch returns the reading at 300 s again, and a new one.
        try store.write([point(5.9, at: base + 300), point(6.0, at: base + 600)], after: base)

        #expect(store.read() == [point(5.5, at: base + 60), point(5.9, at: base + 300), point(6.0, at: base + 600)])
    }

    @Test func pointsOver12HoursOlderThanTheLatestAreLeftOut() throws {
        try store.write([point(5.5, at: base), point(5.8, at: base + 300)], after: nil)

        try store.write([point(6.0, at: base + 12 * 3600 + 300)], after: nil)

        #expect(store.read() == [point(5.8, at: base + 300), point(6.0, at: base + 12 * 3600 + 300)])
    }

    @Test func removeDeletesTheFile() throws {
        try store.write([point(5.5, at: base)], after: nil)

        store.remove()

        #expect(store.read().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: SharedContainer.widgetFetched(in: directory.url).path(percentEncoded: false)))
    }

    @Test func aFileThatCannotBeReadGivesNoPoints() throws {
        try Data("not json".utf8).write(to: SharedContainer.widgetFetched(in: directory.url))

        #expect(store.read().isEmpty)
    }
}
