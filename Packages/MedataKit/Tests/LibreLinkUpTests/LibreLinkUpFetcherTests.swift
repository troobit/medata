import Foundation
@testable import LibreLinkUp
import Platform
import Testing
import WidgetShared

/// One readings request, behind the gate, as the app and the widgets both make it (glucose 5.3,
/// 5.4, 11.5).
final class LibreLinkUpFetcherTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "LibreLinkUpFetcherTests-\(UUID())", directoryHint: .isDirectory)
    private let transport = StubTransport()
    private let credentials = MemoryCredentials()
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var gate: RequestGate { RequestGate(directory: directory) }

    private var fetcher: LibreLinkUpFetcher {
        LibreLinkUpFetcher(client: LibreLinkUpClient(transport: transport), gate: gate, credentials: credentials)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func withTheGateRefusingNoRequestIsSent() async throws {
        try Fixture.session.save(to: credentials)
        #expect(gate.claim(now: t0))

        let outcome = try await fetcher.fetch(now: t0.addingTimeInterval(60), trigger: .appOpen)

        #expect(outcome == .refused)
        #expect(transport.requests.isEmpty)
    }

    @Test func withTheGateOpenOneGraphRequestIsSentWithTheStoredSessionAndItsPointsReturned() async throws {
        try Fixture.session.save(to: credentials)
        transport.reply(Fixture.graph)

        let outcome = try await fetcher.fetch(now: t0, trigger: .appOpen)

        let expected = try await LibreLinkUpClient(transport: Self.replying(Fixture.graph)).graph(Fixture.session)
        #expect(outcome == .fetched(expected))
        #expect(expected.count == 3)
        #expect(transport.requests.count == 1)
        let request = try #require(transport.requests.first)
        #expect(request.url == URL(string: "https://api-eu2.libreview.io/llu/connections/patient-1/graph"))
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer jwt-token")
        #expect(request.value(forHTTPHeaderField: "account-id") == sha256("user-1234"))
    }

    @Test func aFetchSpendsTheSlot() async throws {
        try Fixture.session.save(to: credentials)
        transport.reply(Fixture.graph)

        _ = try await fetcher.fetch(now: t0, trigger: .appOpen)

        #expect(gate.nextOpening(now: t0) == t0.addingTimeInterval(300))
    }

    @Test func a401RecordsAForcedSignInAndSendsNoSecondRequest() async throws {
        try Fixture.session.save(to: credentials)
        transport.reply(#"{"message":"unauthorized"}"#, status: 401)

        await #expect(throws: LibreLinkUpError.forcedSignIn) { try await self.fetcher.fetch(now: self.t0, trigger: .appOpen) }

        #expect(transport.requests.count == 1)
        // A second forced sign-in inside the hour turns on slow mode only if the first was recorded.
        gate.recordForcedSignIn(now: t0.addingTimeInterval(60))
        #expect(gate.nextOpening(now: t0.addingTimeInterval(60)) == t0.addingTimeInterval(900))
    }

    @Test(arguments: [Reply(status: 429, body: ""), Reply(status: 430, body: ""), Reply(status: 403, body: Fixture.cloudflare1015)])
    func aRateSignalRecordsTooFrequentAndSendsNoSecondRequest(_ reply: Reply) async throws {
        try Fixture.session.save(to: credentials)
        transport.reply(reply)

        await #expect(throws: LibreLinkUpError.tooFrequent) { try await self.fetcher.fetch(now: self.t0, trigger: .appOpen) }

        #expect(transport.requests.count == 1)
        #expect(gate.nextOpening(now: t0) == t0.addingTimeInterval(900))
    }

    @Test func anyOtherFailureLeavesTheIntervalAsItWas() async throws {
        try Fixture.session.save(to: credentials)
        transport.fail(URLError(.notConnectedToInternet))

        await #expect(throws: LibreLinkUpError.unreachable) { try await self.fetcher.fetch(now: self.t0, trigger: .appOpen) }

        #expect(gate.nextOpening(now: t0) == t0.addingTimeInterval(300))
    }

    @Test func withNoSessionStoredNoRequestIsSent() async throws {
        let outcome = try await fetcher.fetch(now: t0, trigger: .appOpen)

        #expect(outcome == .signedOut)
        #expect(transport.requests.isEmpty)
    }

    @Test func aSessionThatCannotBeReadIsCredentialsUnavailableAndSendsNothing() async throws {
        let fetcher = LibreLinkUpFetcher(client: LibreLinkUpClient(transport: transport), gate: gate, credentials: UnreadableCredentials())

        await #expect(throws: LibreLinkUpError.credentialsUnavailable) { try await fetcher.fetch(now: self.t0, trigger: .appOpen) }

        #expect(transport.requests.isEmpty)
    }

    private static func replying(_ body: String) -> StubTransport {
        let transport = StubTransport()
        transport.reply(body)
        return transport
    }
}

/// The points a widget fetched, kept for the app to store (glucose 11.5).
final class WidgetFetchedStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "WidgetFetchedStoreTests-\(UUID())", directoryHint: .isDirectory)
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_040)
    private var store: WidgetFetchedStore { WidgetFetchedStore(directory: directory) }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func point(_ minutes: Double, _ mmol: Double = 6.0) -> GlucosePoint {
        GlucosePoint(time: t0.addingTimeInterval(minutes * 60), mmol: mmol, provenance: .cgm, seq: nil)
    }

    @Test func writtenPointsAreEachTimedAfterTheDeliveredThroughTime() throws {
        try store.write([point(-5), point(0), point(5), point(10)], deliveredThrough: t0)

        #expect(store.read() == [point(5), point(10)])
    }

    @Test func pointsAtOrBeforeTheDeliveredThroughTimeAreLeftOutAtTheNextWrite() throws {
        try store.write([point(5), point(10)], deliveredThrough: t0)

        try store.write([point(15)], deliveredThrough: t0.addingTimeInterval(10 * 60))

        #expect(store.read() == [point(15)])
    }

    @Test func withNoDeliveredThroughTimeEveryPointIsKept() throws {
        try store.write([point(-5), point(0)], deliveredThrough: nil)

        #expect(store.read() == [point(-5), point(0)])
    }

    @Test func theFileReadsBackEqualOldestFirst() throws {
        let points = [point(20, 7.4), point(5, 5.1), point(10, 12.9)]

        try store.write(points, deliveredThrough: t0)

        #expect(store.read() == [point(5, 5.1), point(10, 12.9), point(20, 7.4)])
        #expect(WidgetFetchedStore(directory: directory).read() == store.read())
    }

    @Test func aMinuteAlreadyHeldKeepsThePointWrittenFirst() throws {
        try store.write([point(5, 5.1)], deliveredThrough: t0)

        try store.write([point(5, 5.9), point(10, 6.2)], deliveredThrough: t0)

        #expect(store.read() == [point(5, 5.1), point(10, 6.2)])
    }

    @Test func removeDeletesTheFile() throws {
        try store.write([point(5)], deliveredThrough: t0)

        try store.remove()

        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: SharedContainer.widgetFetched).path(percentEncoded: false)))
        #expect(store.read().isEmpty)
    }

    @Test func removingWhenThereIsNoFileIsNotAnError() throws {
        try store.remove()
    }

    @Test func withNoFileThereAreNoPoints() {
        #expect(store.read().isEmpty)
    }
}
