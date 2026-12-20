import CryptoKit
import Foundation
@testable import LibreLinkUp
import Platform
import Synchronization
import Testing
import WidgetShared

/// `LibreLinkUpClient` and `LibreLinkUpSession` through a stub transport, with responses in the
/// form the `research` branch records (`docs/agent-notes/librelinkup-api.md` there) (glucose 1.2,
/// 1.3, 3.3, 5.1, 5.2, 5.6, 5.7).
struct LibreLinkUpClientTests {
    private let transport = StubTransport()
    private var client: LibreLinkUpClient { LibreLinkUpClient(transport: transport) }

    // MARK: Sign-in (5.1, 5.7)

    @Test func aSignInGivesTheTokenItsExpiryAndTheHashedUserIdentifier() async throws {
        transport.reply(Fixture.signedIn)

        let auth = try await client.signIn(email: "a@example.com", password: "secret")

        #expect(auth.token == "jwt-token")
        #expect(auth.expires == Date(timeIntervalSince1970: 1_795_000_000))
        #expect(auth.accountID == sha256("user-1234"))
        #expect(auth.host == URL(string: "https://api-eu.libreview.io")!)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url == URL(string: "https://api-eu.libreview.io/llu/auth/login"))
        let body = try JSONDecoder().decode([String: String].self, from: try #require(request.httpBody))
        #expect(body == ["email": "a@example.com", "password": "secret"])
    }

    @Test func aRedirectRepeatsTheSignInOnceAtTheRegionalHostAndKeepsIt() async throws {
        transport.reply(Fixture.redirect("eu2"))
        transport.reply(Fixture.signedIn)

        let auth = try await client.signIn(email: "a@example.com", password: "secret")

        #expect(transport.requests.map(\.url) == [
            URL(string: "https://api-eu.libreview.io/llu/auth/login"), URL(string: "https://api-eu2.libreview.io/llu/auth/login"),
        ])
        #expect(auth.host == URL(string: "https://api-eu2.libreview.io")!)
    }

    @Test func aSecondRedirectIsNotFollowed() async throws {
        transport.reply(Fixture.redirect("eu2"))
        transport.reply(Fixture.redirect("us"))

        await #expect(throws: LibreLinkUpError.unrecognised) { try await client.signIn(email: "a", password: "b") }
        #expect(transport.requests.count == 2)
    }

    @Test func aRegionThatIsNotAPlainNameIsNotFollowed() async throws {
        transport.reply(Fixture.redirect("evil.example/x"))

        await #expect(throws: LibreLinkUpError.unrecognised) { try await client.signIn(email: "a", password: "b") }
        #expect(transport.requests.count == 1)
    }

    @Test func status4IsAnAccountStepPendingInLibreLinkUpsOwnApp() async throws {
        transport.reply(#"{"status":4,"data":{"step":{"type":"tou","componentName":"AcceptDocument"}}}"#)
        await #expect(throws: LibreLinkUpError.accountStepPending) { try await client.signIn(email: "a", password: "b") }
    }

    @Test(arguments: [
        Reply(status: 200, body: #"{"status":2,"error":{"message":"notAuthenticated"}}"#),
        Reply(status: 401, body: #"{"status":2}"#),
    ])
    func aRejectedSignIn(_ reply: Reply) async throws {
        transport.reply(reply)
        await #expect(throws: LibreLinkUpError.signInRejected) { try await client.signIn(email: "a", password: "b") }
    }

    // MARK: Connections (5.2)

    @Test(arguments: [(0, LibreLinkUpError.followsNoOne), (2, .followsSeveral)])
    func anAccountMustFollowOnePerson(_ count: Int, _ error: LibreLinkUpError) async throws {
        transport.reply(Fixture.connections(count))
        await #expect(throws: error) { try await client.patient(Fixture.auth) }
    }

    @Test func anAccountFollowingOnePersonGivesTheirPatientIdentifier() async throws {
        transport.reply(Fixture.connections(1))

        #expect(try await client.patient(Fixture.auth) == "patient-1")
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "GET")
        #expect(request.url == URL(string: "https://api-eu2.libreview.io/llu/connections"))
    }

    // MARK: Readings (1.2, 1.3, 3.3)

    @Test func theLatestMeasurementAndEveryHistoryEntryBecomeCgmPoints() async throws {
        transport.reply(Fixture.graph)

        let points = try await client.graph(Fixture.session)

        // Oldest first; 100, 104 and 108 mg/dL are 5.5, 5.8 and 6.0 mmol/L (1.3).
        #expect(points == [
            GlucosePoint(time: utc("2026-07-10T13:00:00Z"), mmol: 5.5, provenance: .cgm, seq: nil),
            GlucosePoint(time: utc("2026-07-10T13:05:00Z"), mmol: 5.8, provenance: .cgm, seq: nil),
            GlucosePoint(time: utc("2026-07-10T23:10:00Z"), mmol: 6.0, provenance: .cgm, seq: nil),
        ])
        #expect(transport.requests.first?.url == URL(string: "https://api-eu2.libreview.io/llu/connections/patient-1/graph"))
    }

    @Test(arguments: [
        #"{"FactoryTimestamp":"not a date","ValueInMgPerDl":100}"#,
        #"{"FactoryTimestamp":"7/10/2026 1:15:00 PM"}"#,
        #"{"FactoryTimestamp":"7/10/2026 1:15:00 PM","ValueInMgPerDl":"high"}"#,
    ])
    func oneMalformedEntryFailsTheWholeResponse(_ entry: String) async throws {
        transport.reply(Fixture.graph(history: [Fixture.entry("7/10/2026 1:00:00 PM", 100), entry]))
        await #expect(throws: LibreLinkUpError.unrecognised) { try await client.graph(Fixture.session) }
    }

    // MARK: Responses (5.5, 5.6, 3.3)

    @Test(arguments: [
        (Reply(status: 429, body: ""), LibreLinkUpError.tooFrequent),
        (Reply(status: 430, body: ""), .tooFrequent),
        (Reply(status: 403, body: Fixture.cloudflare1015), .tooFrequent),
        (Reply(status: 503, body: "error code: 1015"), .tooFrequent),
        (Reply(status: 401, body: #"{"message":"Unauthorized"}"#), .forcedSignIn),
        (Reply(status: 403, body: #"{"data":{"minimumVersion":"4.17.0"},"status":920}"#), .updateRequired),
        (Reply(status: 403, body: #"{"status":3}"#), .unrecognised),
        (Reply(status: 500, body: ""), .unrecognised),
        (Reply(status: 200, body: "<html></html>"), .unrecognised),
        (Reply(status: 200, body: #"{"status":0,"data":{}}"#), .unrecognised),
    ])
    func eachResponseOfTheTable(_ reply: Reply, _ error: LibreLinkUpError) async throws {
        transport.reply(reply)
        await #expect(throws: error) { try await client.graph(Fixture.session) }
    }

    @Test(arguments: [URLError(.timedOut), URLError(.notConnectedToInternet), URLError(.cannotFindHost)])
    func aTransportErrorOrTimeoutIsUnreachable(_ failure: URLError) async throws {
        transport.fail(failure)
        await #expect(throws: LibreLinkUpError.unreachable) { try await client.graph(Fixture.session) }
    }

    @Test func everyRequestTimesOutAfter15Seconds() async throws {
        transport.reply(Fixture.signedIn)
        transport.reply(Fixture.connections(1))
        transport.reply(Fixture.graph)
        _ = try await client.signIn(email: "a", password: "b")
        _ = try await client.patient(Fixture.auth)
        _ = try await client.graph(Fixture.session)

        #expect(transport.requests.map(\.timeoutInterval) == [15, 15, 15])
    }

    // MARK: Headers (platform 2.4)

    @Test func everyRequestCarriesTheProductAndVersionAndNothingAboutTheUserBeforeSignIn() async throws {
        transport.reply(Fixture.signedIn)
        _ = try await client.signIn(email: "a", password: "b")

        let headers = try #require(transport.requests.first?.allHTTPHeaderFields)
        #expect(headers == ["product": "llu.ios", "version": LibreLinkUpClient.version, "Content-Type": "application/json"])
    }

    @Test func aSignedInRequestAlsoCarriesTheTokenAndTheHashedAccountAndNothingElse() async throws {
        transport.reply(Fixture.connections(1))
        transport.reply(Fixture.graph)
        _ = try await client.patient(Fixture.auth)
        _ = try await client.graph(Fixture.session)

        let expected = [
            "product": "llu.ios", "version": LibreLinkUpClient.version, "Authorization": "Bearer jwt-token", "account-id": sha256("user-1234"),
        ]
        #expect(transport.requests.map(\.allHTTPHeaderFields) == [expected, expected])
        #expect(transport.requests.allSatisfy { $0.httpBody == nil })
    }
}

struct LibreLinkUpSessionTests {
    @Test func theSessionRoundTripsThroughCredentialsAsOneJSONString() throws {
        let credentials = MemoryCredentials()

        try Fixture.session.save(to: credentials)

        let json = try #require(try credentials.get(.libreLinkUpSession))
        #expect(try JSONDecoder().decode(LibreLinkUpSession.self, from: Data(json.utf8)) == Fixture.session)
        #expect(try LibreLinkUpSession.load(from: credentials) == Fixture.session)
        #expect(credentials.keys == [.libreLinkUpSession])
    }

    @Test func noStoredSessionLoadsAsNil() throws {
        #expect(try LibreLinkUpSession.load(from: MemoryCredentials()) == nil)
    }

    @Test func credentialsThatCannotBeReadAreCredentialsUnavailable() throws {
        #expect(throws: LibreLinkUpError.credentialsUnavailable) { try LibreLinkUpSession.load(from: UnreadableCredentials()) }
        #expect(throws: LibreLinkUpError.credentialsUnavailable) { try Fixture.session.save(to: UnreadableCredentials()) }
    }

    @Test func aStoredSessionThatDoesNotDecodeIsCredentialsUnavailable() throws {
        let credentials = MemoryCredentials()
        try credentials.set("{}", for: .libreLinkUpSession)
        #expect(throws: LibreLinkUpError.credentialsUnavailable) { try LibreLinkUpSession.load(from: credentials) }
    }
}

// MARK: Fixtures

enum Fixture {
    static let auth = LibreLinkUpAuth(
        token: "jwt-token", expires: Date(timeIntervalSince1970: 1_795_000_000), host: URL(string: "https://api-eu2.libreview.io")!,
        accountID: sha256("user-1234")
    )
    static let session = LibreLinkUpSession(auth: auth, patientID: "patient-1")

    static let signedIn = #"""
        {"status":0,"data":{"user":{"id":"user-1234","country":"IE"},
         "authTicket":{"token":"jwt-token","expires":1795000000,"duration":15552000000}}}
        """#

    static func redirect(_ region: String) -> String {
        #"{"status":0,"data":{"redirect":true,"region":"\#(region)"}}"#
    }

    static func connections(_ count: Int) -> String {
        let people = (0..<count).map { #"{"patientId":"patient-\#($0 + 1)","firstName":"A","lastName":"B"}"# }
        return #"{"status":0,"data":[\#(people.joined(separator: ","))]}"#
    }

    static func entry(_ factoryTimestamp: String, _ mgPerDl: Int) -> String {
        #"""
        {"FactoryTimestamp":"\#(factoryTimestamp)","Timestamp":"7/10/2026 2:00:00 PM","ValueInMgPerDl":\#(mgPerDl),
         "Value":5.5,"GlucoseUnits":0,"isHigh":false,"isLow":false}
        """#
    }

    /// The latest measurement at 23:10 UTC, after noon, and two history entries.
    static let graph = graph(history: [entry("7/10/2026 1:00:00 PM", 100), entry("7/10/2026 1:05:00 PM", 104)])

    static func graph(history: [String]) -> String {
        #"""
        {"status":0,"data":{"connection":{"patientId":"patient-1","glucoseMeasurement":
          {"FactoryTimestamp":"7/10/2026 11:10:00 PM","Timestamp":"7/11/2026 12:10:00 AM","ValueInMgPerDl":108,"TrendArrow":3}},
         "activeSensors":[],"graphData":[\#(history.joined(separator: ","))]}}
        """#
    }

    /// The page Cloudflare serves when it rate-limits a client.
    static let cloudflare1015 = """
        <!DOCTYPE html><html><head><title>Access denied | api-eu.libreview.io used Cloudflare to restrict access</title></head>
        <body><h1><span class="cf-error-type">Error</span><span class="cf-error-code">1015</span></h1>
        <h2 class="cf-subheadline">You are being rate limited</h2></body></html>
        """
}

func sha256(_ value: String) -> String {
    SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
}

func utc(_ iso: String) -> Date {
    try! Date(iso, strategy: .iso8601)
}

struct Reply: Sendable, CustomTestStringConvertible {
    let status: Int
    let body: String

    var testDescription: String { "\(status) \(body.prefix(40))" }
}

/// A transport that answers each request with the next reply queued, recording the requests.
final class StubTransport: LibreLinkUpTransport {
    private struct State {
        var replies: [Result<Reply, URLError>] = []
        var requests: [URLRequest] = []
    }

    private let state = Mutex(State())

    var requests: [URLRequest] { state.withLock { $0.requests } }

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

/// Credentials kept in memory, as `swift test` has no Keychain access group.
final class MemoryCredentials: CredentialStore {
    private let secrets = Mutex<[CredentialKey: String]>([:])

    var keys: Set<CredentialKey> { secrets.withLock { Set($0.keys) } }

    func set(_ secret: String, for key: CredentialKey) throws {
        secrets.withLock { $0[key] = secret }
    }

    func get(_ key: CredentialKey) throws -> String? {
        secrets.withLock { $0[key] }
    }

    func delete(_ key: CredentialKey) throws {
        _ = secrets.withLock { $0.removeValue(forKey: key) }
    }
}

/// A store that cannot be read or written, as the Keychain before the first unlock.
struct UnreadableCredentials: CredentialStore {
    struct Locked: Error {}

    func set(_ secret: String, for key: CredentialKey) throws {
        throw Locked()
    }

    func get(_ key: CredentialKey) throws -> String? {
        throw Locked()
    }

    func delete(_ key: CredentialKey) throws {
        throw Locked()
    }
}
