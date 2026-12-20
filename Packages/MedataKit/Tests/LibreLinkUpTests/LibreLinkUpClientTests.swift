import Foundation
import Platform
import Testing
import WidgetShared
@testable import LibreLinkUp

/// The client through a stub transport, with recorded responses (glucose 1.2, 1.3, 3.3, 5.1, 5.2, 5.6, 5.7).
struct LibreLinkUpClientTests {
    private let transport = StubTransport()
    private var client: LibreLinkUpClient { LibreLinkUpClient(transport: transport) }

    private func error(_ run: () async throws -> some Sendable) async -> LibreLinkUpError? {
        do {
            _ = try await run()
            return nil
        } catch {
            return error as? LibreLinkUpError
        }
    }

    // MARK: Sign-in (5.1, 5.7)

    @Test func signInGivesTheTokenItsExpiryAndTheUserIdentifier() async throws {
        transport.queue(Recorded.signIn)

        let signIn = try await client.signIn(email: "a@example.com", password: "secret")

        #expect(signIn.token == "jwt-token")
        #expect(signIn.expires == Date(timeIntervalSince1970: 1_795_000_000))
        #expect(signIn.userID == "user-1234")
        #expect(signIn.host == LibreLinkUpClient.firstHost)
        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://\(LibreLinkUpClient.firstHost)/llu/auth/login")
        #expect(request.httpMethod == "POST")
        let body = try JSONDecoder().decode([String: String].self, from: try #require(request.httpBody))
        #expect(body == ["email": "a@example.com", "password": "secret"])
    }

    @Test func aRedirectRepeatsOnceAtTheRegionalHostAndKeepsIt() async throws {
        transport.queue(Recorded.redirect)
        transport.queue(Recorded.signIn)

        let signIn = try await client.signIn(email: "a@example.com", password: "secret")

        #expect(signIn.host == "api-eu2.libreview.io")
        #expect(transport.requests.map { $0.url?.host() } == [LibreLinkUpClient.firstHost, "api-eu2.libreview.io"])
    }

    @Test func aSecondRedirectIsNotFollowed() async {
        transport.queue(Recorded.redirect)
        transport.queue(Recorded.redirect)

        #expect(await error { try await client.signIn(email: "a", password: "b") } == .unrecognised)
        #expect(transport.requests.count == 2)
    }

    @Test func aRegionThatIsNotAHostLabelIsNotFollowed() async {
        transport.queue("""
            { "status": 0, "data": { "redirect": true, "region": "x.example.com/" } }
            """)

        #expect(await error { try await client.signIn(email: "a", password: "b") } == .unrecognised)
        #expect(transport.requests.count == 1)
    }

    @Test func statusFourIsAnAccountStepPending() async {
        transport.queue(Recorded.accountStep)

        #expect(await error { try await client.signIn(email: "a", password: "b") } == .accountStepPending)
    }

    @Test func aRejectionIsSignInRejected() async {
        transport.queue(Recorded.rejected)
        #expect(await error { try await client.signIn(email: "a", password: "b") } == .signInRejected)

        transport.queue("", status: 401)
        #expect(await error { try await client.signIn(email: "a", password: "b") } == .signInRejected)
    }

    @Test func signInStartsAtTheHostItIsGiven() async throws {
        transport.queue(Recorded.signIn)

        let signIn = try await client.signIn(email: "a", password: "b", host: "api-de.libreview.io")

        #expect(signIn.host == "api-de.libreview.io")
        #expect(transport.requests.first?.url?.host() == "api-de.libreview.io")
    }

    // MARK: Connections (5.2)

    @Test func followingNoOneFails() async {
        transport.queue(Recorded.connections([]))

        #expect(await error { try await client.patient(of: session) } == .followsNoOne)
    }

    @Test func followingOnePersonGivesThePatientIdentifier() async throws {
        transport.queue(Recorded.connections(["patient-1"]))

        #expect(try await client.patient(of: session) == "patient-1")
        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://api-eu2.libreview.io/llu/connections")
        #expect(request.httpMethod == "GET")
    }

    @Test func followingTwoPeopleFails() async {
        transport.queue(Recorded.connections(["patient-1", "patient-2"]))

        #expect(await error { try await client.patient(of: session) } == .followsSeveral)
    }

    // MARK: Graph (1.2, 1.3, 3.3)

    @Test func theLatestMeasurementAndEveryHistoryEntryBecomeCgmPoints() async throws {
        transport.queue(Recorded.graph)

        let points = try await client.graph(session)

        #expect(points == [
            GlucosePoint(time: utc("2026-07-10T13:00:00Z"), mmol: 5.5, provenance: .cgm, seq: nil),
            GlucosePoint(time: utc("2026-07-10T13:05:00Z"), mmol: 5.8, provenance: .cgm, seq: nil),
            GlucosePoint(time: utc("2026-07-10T13:10:00Z"), mmol: 6.0, provenance: .cgm, seq: nil),
        ])
        #expect(transport.requests.first?.url?.absoluteString == "https://api-eu2.libreview.io/llu/connections/patient-1/graph")
    }

    @Test func theTimeIsParsedAsUtcWhateverTheLocaleAndTheHourOfDay() async throws {
        transport.queue(Recorded.graph(
            latest: nil,
            history: [Recorded.entry("1/5/2027 12:00:00 AM", "90"), Recorded.entry("12/31/2026 12:30:05 PM", "90")]
        ))

        let points = try await client.graph(session)

        #expect(points.map(\.time) == [utc("2027-01-05T00:00:00Z"), utc("2026-12-31T12:30:05Z")])
    }

    @Test func theValueIsConvertedFromMgPerDl() async throws {
        // 99 mg/dL is 5.4944 and 100 is 5.5499: each rounds to one decimal place (1.3).
        transport.queue(Recorded.graph(
            latest: nil, history: [Recorded.entry("7/10/2026 1:00:00 PM", "99"), Recorded.entry("7/10/2026 1:05:00 PM", "100")]
        ))

        #expect(try await client.graph(session).map(\.mmol) == [5.5, 5.5])
        #expect(GlucoseRules.mmol(fromMgPerDl: 99) == 5.5)
    }

    @Test func aGraphWithNoLatestMeasurementGivesTheHistory() async throws {
        transport.queue(Recorded.graph(latest: nil, history: [Recorded.entry("7/10/2026 1:00:00 PM", "100")]))

        #expect(try await client.graph(session).count == 1)
    }

    @Test(arguments: [
        Recorded.entry("2026-07-10T13:05:00Z", "104"),
        Recorded.entry("7/10/2026 1:05:00 PM", "\"high\""),
        "{ \"FactoryTimestamp\": \"7/10/2026 1:05:00 PM\" }",
    ])
    func oneMalformedEntryFailsTheWholeResponse(entry: String) async {
        transport.queue(Recorded.graph(latest: nil, history: [Recorded.entry("7/10/2026 1:00:00 PM", "100"), entry]))
        #expect(await error { try await client.graph(session) } == .unrecognised)

        transport.queue(Recorded.graph(latest: entry, history: [Recorded.entry("7/10/2026 1:00:00 PM", "100")]))
        #expect(await error { try await client.graph(session) } == .unrecognised)
    }

    // MARK: The response table (5.5, 5.6)

    @Test(arguments: [429, 430])
    func aRateStatusIsTooFrequent(status: Int) async {
        transport.queue("", status: status)

        #expect(await error { try await client.graph(session) } == .tooFrequent)
    }

    @Test(arguments: [403, 429, 200])
    func aCloudflareRateLimitPageIsTooFrequent(status: Int) async {
        transport.queue(Recorded.cloudflare, status: status)

        #expect(await error { try await client.graph(session) } == .tooFrequent)
    }

    @Test func unauthorisedOnGraphIsAForcedSignIn() async {
        transport.queue("", status: 401)

        #expect(await error { try await client.graph(session) } == .forcedSignIn)
    }

    @Test func forbiddenWithStatus920IsUpdateRequired() async {
        transport.queue(Recorded.versionFloor, status: 403)
        #expect(await error { try await client.graph(session) } == .updateRequired)

        transport.queue(Recorded.versionFloor, status: 403)
        #expect(await error { try await client.signIn(email: "a", password: "b") } == .updateRequired)
    }

    @Test(arguments: [(403, "{}"), (500, ""), (404, "{ \"status\": 0 }"), (200, "not json"), (200, "{ \"status\": 0 }"), (200, "{ \"status\": 7, \"data\": {} }")])
    func anyOtherStatusOrABodyThatDoesNotDecodeIsUnrecognised(status: Int, body: String) async {
        transport.queue(body, status: status)
        #expect(await error { try await client.graph(session) } == .unrecognised)

        transport.queue(body, status: status)
        #expect(await error { try await client.patient(of: session) } == .unrecognised)

        transport.queue(body, status: status)
        #expect(await error { try await client.signIn(email: "a", password: "b") } == .unrecognised)
    }

    @Test func aTransportErrorOrATimeoutIsUnreachable() async {
        transport.queue(failure: URLError(.notConnectedToInternet))
        #expect(await error { try await client.graph(session) } == .unreachable)

        transport.queue(failure: URLError(.timedOut))
        #expect(await error { try await client.signIn(email: "a", password: "b") } == .unreachable)
    }

    @Test func everyRequestTimesOutAfter15Seconds() async throws {
        transport.queue(Recorded.signIn)
        transport.queue(Recorded.connections(["patient-1"]))
        transport.queue(Recorded.graph)

        _ = try await client.signIn(email: "a", password: "b")
        _ = try await client.patient(of: session)
        _ = try await client.graph(session)

        #expect(transport.requests.map(\.timeoutInterval) == [15, 15, 15])
        #expect(LibreLinkUpClient.session.configuration.timeoutIntervalForRequest == 15)
    }

    // MARK: Headers (platform 2.4)

    @Test func signInCarriesProductAndVersionAndNothingAboutAnAccount() async throws {
        transport.queue(Recorded.signIn)

        _ = try await client.signIn(email: "a", password: "b")

        // The content type describes the body the sign-in posts.
        #expect(transport.requests.first?.allHTTPHeaderFields == [
            "product": LibreLinkUpClient.product, "version": LibreLinkUpClient.version,
            "Content-Type": "application/json;charset=UTF-8",
        ])
    }

    @Test func aSignedInRequestCarriesTheTokenAndTheHashedAccountIdentifierAndNothingElse() async throws {
        transport.queue(Recorded.connections(["patient-1"]))
        transport.queue(Recorded.graph)

        _ = try await client.patient(of: session)
        _ = try await client.graph(session)

        #expect(session.accountID == LibreLinkUpSignIn.accountID(forUser: "user-1234"))
        for request in transport.requests {
            #expect(request.allHTTPHeaderFields == [
                "product": LibreLinkUpClient.product, "version": LibreLinkUpClient.version,
                "Authorization": "Bearer jwt-token", "account-id": session.accountID,
            ])
        }
    }

    @Test func theAccountIdentifierIsTheSha256OfTheUserIdentifier() {
        // SHA-256 of the empty string and of `abc`, the published test vectors.
        #expect(LibreLinkUpSignIn.accountID(forUser: "") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(LibreLinkUpSignIn.accountID(forUser: "abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}

/// The session in `Credentials` (platform 3.1; glucose 5.6).
struct LibreLinkUpSessionTests {
    private let credentials = MemoryCredentials()

    @Test func theSessionRoundTripsAsOneJsonString() throws {
        try session.save(to: credentials)

        let stored = try #require(try credentials.get(.libreLinkUpSession))
        #expect(try JSONSerialization.jsonObject(with: Data(stored.utf8)) is [String: Any])
        #expect(try LibreLinkUpSession.read(from: credentials) == session)
    }

    @Test func noStoredSessionReadsAsNone() throws {
        #expect(try LibreLinkUpSession.read(from: credentials) == nil)
    }

    @Test func credentialsThatCannotBeReadGiveCredentialsUnavailable() throws {
        try session.save(to: credentials)
        credentials.unreadable = true

        #expect(throws: LibreLinkUpError.credentialsUnavailable) { try LibreLinkUpSession.read(from: credentials) }
    }

    @Test func aStoredSessionThatDoesNotDecodeGivesCredentialsUnavailable() throws {
        try credentials.set("{}", for: .libreLinkUpSession)

        #expect(throws: LibreLinkUpError.credentialsUnavailable) { try LibreLinkUpSession.read(from: credentials) }
    }

    @Test func aSignInAndAPatientMakeTheSession() {
        let signIn = LibreLinkUpSignIn(token: "jwt-token", expires: session.expires, userID: "user-1234", host: "api-eu2.libreview.io")

        #expect(signIn.session(patientID: "patient-1") == session)
    }
}
