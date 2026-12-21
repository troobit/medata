import Foundation
import LibreLinkUp
import Platform
import Synchronization
import Testing
import WidgetShared

/// How the widgets' timeline is built (glucose 11.2–11.5): from the snapshot the app wrote, with a
/// fetch from LibreLinkUp only while it is the selected `cgm` connection, under the shared gate.
struct GlucoseTimelineTests {
    private let container = FileManager.default.temporaryDirectory.appending(path: "GlucoseTimelineTests-\(UUID())", directoryHint: .isDirectory)
    private let transport = WidgetStubTransport()
    private let credentials = RecordingCredentials()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let target = TargetRange(lower: 3.9, upper: 10.0)

    private var builder: GlucoseTimelineBuilder {
        GlucoseTimelineBuilder(container: container, client: LibreLinkUpClient(transport: transport), credentials: credentials, now: { [now] in now })
    }

    private var gate: RequestGate { RequestGate(directory: container) }

    private func cgm(_ mmol: Double, minutesAgo: Double, seq: Int64? = nil) -> GlucosePoint {
        GlucosePoint(time: now - minutesAgo * 60, mmol: mmol, provenance: .cgm, seq: seq)
    }

    /// A snapshot holding one stored reading of 6.0 taken 10 minutes ago and delivered through then.
    private func writeSnapshot(libreLinkUpSelected: Bool) throws -> GlucoseSnapshot {
        let snapshot = GlucoseSnapshot(
            points: [cgm(6.0, minutesAgo: 10, seq: 1)], holdWindowMinutes: 15, target: target,
            libreLinkUpSelected: libreLinkUpSelected, cgmDeliveredThrough: now - 600
        )
        try snapshot.write(to: container)
        return snapshot
    }

    private func signIn() throws {
        try LibreLinkUpSession(token: "token", expires: now + 86_400, host: LibreLinkUpClient.firstHost, accountID: "account", patientID: "patient-1")
            .save(to: credentials)
        credentials.forgetReads()
    }

    /// A graph answer with one reading taken `minutesAgo`.
    private func graph(_ mgPerDl: Int, minutesAgo: Double) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "M/d/yyyy h:mm:ss a"
        let entry = #"{ "FactoryTimestamp": "\#(format.string(from: now - minutesAgo * 60))", "ValueInMgPerDl": \#(mgPerDl) }"#
        return #"{ "status": 0, "data": { "connection": { "glucoseMeasurement": \#(entry) }, "graphData": [] } }"#
    }

    private func planned(_ points: [GlucosePoint], chart: Bool = false) -> [TimelinePlan.Entry] {
        TimelinePlan.entries(points: points, settings: .init(holdWindowMinutes: 15, target: target), now: now, chart: chart)
    }

    // MARK: The snapshot

    @Test func withNoSnapshotTheEntryIsTheDash() async {
        let timeline = await builder.timeline(chart: false)

        #expect(timeline.entries.map(\.display.value) == ["—"])
        #expect(timeline.entries.first?.display == GlucoseDisplay(nil, target: target))
        #expect(timeline.reload == .atEnd)
        #expect(transport.requests.isEmpty)
    }

    @Test func theEntriesAreThePlanOverTheSnapshot() async throws {
        let snapshot = try writeSnapshot(libreLinkUpSelected: false)

        let timeline = await builder.timeline(chart: false)

        let plan = planned(snapshot.points)
        #expect(timeline.entries.map(\.date) == plan.map(\.date))
        #expect(timeline.entries.map(\.display) == plan.map(\.display))
        #expect(timeline.entries.first?.display.value == "6.0")
        #expect(timeline.reload == .atEnd)
    }

    @Test func theChartWidgetsEntriesCarryTheLine() async throws {
        let snapshot = try writeSnapshot(libreLinkUpSelected: false)

        let timeline = await builder.timeline(chart: true)

        #expect(timeline.entries.map(\.chart) == planned(snapshot.points, chart: true).map(\.chart))
        #expect(timeline.entries.first?.chart == snapshot.points)
    }

    // MARK: Fetching (11.5)

    @Test func nothingIsFetchedWhileLibreLinkUpIsNotSelected() async throws {
        _ = try writeSnapshot(libreLinkUpSelected: false)
        try signIn()

        _ = await builder.timeline(chart: false)

        #expect(transport.requests.isEmpty)
        #expect(credentials.reads.isEmpty)
        #expect(WidgetFetchedStore(directory: container).read().isEmpty)
        #expect(gate.nextOpening(now: now) == now, "no slot was spent")
    }

    @Test func whileLibreLinkUpIsSelectedItFetchesKeepsAndShowsThePoints() async throws {
        let snapshot = try writeSnapshot(libreLinkUpSelected: true)
        try signIn()
        transport.queue(graph(126, minutesAgo: 2))

        let timeline = await builder.timeline(chart: false)

        // One request, for the readings, and only the session was read from the credentials.
        #expect(transport.requests.map { $0.url?.path() } == ["/llu/connections/patient-1/graph"])
        #expect(credentials.reads == [.libreLinkUpSession])
        let fetched = cgm(7.0, minutesAgo: 2)
        #expect(WidgetFetchedStore(directory: container).read() == [fetched])
        #expect(timeline.entries.map(\.display) == planned(snapshot.merged(with: [fetched])).map(\.display))
        #expect(timeline.entries.first?.display.value == "7.0")
        #expect(timeline.reload == .after(gate.nextOpening(now: now)))
        #expect(timeline.reload == .after(now + RequestGate.interval))
    }

    @Test func aFailedFetchLeavesTheEntriesAsTheSnapshotGivesThem() async throws {
        let snapshot = try writeSnapshot(libreLinkUpSelected: true)
        try signIn()
        transport.queue("not json", status: 500)

        let timeline = await builder.timeline(chart: false)

        #expect(transport.requests.count == 1)
        #expect(timeline.entries.map(\.display) == planned(snapshot.points).map(\.display))
        #expect(WidgetFetchedStore(directory: container).read().isEmpty)
        #expect(timeline.reload == .after(now + RequestGate.interval))
    }

    @Test func aRefusedFetchSendsNothingAndReloadsWhenTheGateOpens() async throws {
        let snapshot = try writeSnapshot(libreLinkUpSelected: true)
        try signIn()
        // The app sent a request 100 seconds ago.
        #expect(gate.claim(now: now - 100))

        let timeline = await builder.timeline(chart: false)

        #expect(transport.requests.isEmpty)
        #expect(timeline.entries.map(\.display) == planned(snapshot.points).map(\.display))
        #expect(timeline.reload == .after(now + 200))
    }

    /// What an earlier build of the timeline fetched is still shown while nothing newer can be had.
    @Test func pointsFetchedBeforeAreShownWhenTheFetchIsRefused() async throws {
        let snapshot = try writeSnapshot(libreLinkUpSelected: true)
        try signIn()
        let fetched = cgm(7.4, minutesAgo: 3)
        try WidgetFetchedStore(directory: container).write([fetched], after: snapshot.cgmDeliveredThrough)
        #expect(gate.claim(now: now - 100))

        let timeline = await builder.timeline(chart: false)

        #expect(timeline.entries.first?.display.value == "7.4")
    }

    /// A 401 is recorded in the gate and the widget stops there: the app signs in again.
    @Test func aRefusedSessionIsRecordedAndNoOtherRequestIsMade() async throws {
        _ = try writeSnapshot(libreLinkUpSelected: true)
        try signIn()
        transport.queue("", status: 401)

        _ = await builder.timeline(chart: false)
        // A second 401 inside the hour is what starts slow mode, so the first was recorded.
        gate.recordForcedSignIn(now: now)

        #expect(transport.requests.count == 1)
        #expect(credentials.reads == [.libreLinkUpSession])
        #expect(gate.nextOpening(now: now) == now + RequestGate.slowInterval)
    }

    /// With no session nothing is sent and no slot is spent; the next build is one interval on,
    /// not at once.
    @Test func withNoSessionNothingIsSent() async throws {
        _ = try writeSnapshot(libreLinkUpSelected: true)

        let timeline = await builder.timeline(chart: false)

        #expect(transport.requests.isEmpty)
        #expect(timeline.reload == .after(now + RequestGate.interval))
    }

    /// What the system shows in the gallery and while it waits is the snapshot alone: no request.
    @Test func theSnapshotEntryMakesNoRequest() async throws {
        _ = try writeSnapshot(libreLinkUpSelected: true)
        try signIn()

        let entry = builder.current(chart: false)

        #expect(entry.display.value == "6.0")
        #expect(transport.requests.isEmpty)
    }
}

/// Answers each request with the next queued response and keeps what was sent.
final class WidgetStubTransport: LibreLinkUpTransport {
    private struct State {
        var answers: [(status: Int, body: String)] = []
        var requests: [URLRequest] = []
    }

    private let state = Mutex(State())

    var requests: [URLRequest] { state.withLock { $0.requests } }

    func queue(_ body: String, status: Int = 200) {
        state.withLock { $0.answers.append((status, body)) }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let answer = state.withLock { state in
            state.requests.append(request)
            return state.answers.isEmpty ? nil : state.answers.removeFirst()
        }
        guard let answer, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: nil) else {
            throw URLError(.notConnectedToInternet)
        }
        return (Data(answer.body.utf8), response)
    }
}

/// Credentials in memory that remember which keys were read.
final class RecordingCredentials: CredentialStore {
    private struct State {
        var secrets: [CredentialKey: String] = [:]
        var reads: [CredentialKey] = []
    }

    private let state = Mutex(State())

    var reads: [CredentialKey] { state.withLock { $0.reads } }

    func forgetReads() { state.withLock { $0.reads = [] } }
    func set(_ secret: String, for key: CredentialKey) throws { state.withLock { $0.secrets[key] = secret } }
    func delete(_ key: CredentialKey) throws { state.withLock { $0.secrets[key] = nil } }

    func get(_ key: CredentialKey) throws -> String? {
        state.withLock { state in
            state.reads.append(key)
            return state.secrets[key]
        }
    }
}
