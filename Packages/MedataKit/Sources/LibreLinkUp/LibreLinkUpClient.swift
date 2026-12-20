import Foundation
import WidgetShared

/// Why a LibreLinkUp request gave nothing. The `Glucose` module maps each to a `SourceFailure`.
public enum LibreLinkUpError: String, Error, Sendable, Equatable, CaseIterable {
    /// A status or a body not in the expected form (glucose 3.3).
    case unrecognised
    /// The email and password were rejected (5.7).
    case signInRejected
    /// The account has terms, a privacy notice or an email confirmation waiting in LibreLinkUp's own app (5.1).
    case accountStepPending
    /// The account follows no one, or more than one person (5.2).
    case followsNoOne, followsSeveral
    /// LibreLinkUp signalled the request rate (5.5).
    case tooFrequent
    /// LibreLinkUp refuses this client version (5.6).
    case updateRequired
    /// The network failed or the request timed out (5.6).
    case unreachable
    /// The stored session cannot be read (5.6).
    case credentialsUnavailable
    /// A readings request was answered 401: the session is no longer accepted (5.5).
    case forcedSignIn
}

/// What sends a request. `URLSession` in the app and the widgets, a stub in tests.
public protocol LibreLinkUpTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

extension URLSession: LibreLinkUpTransport {
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }
}

/// The three LibreLinkUp requests and how each answer is read (glucose design, LibreLinkUp). It
/// keeps nothing: the caller holds the session. The API is the one observed on the `research`
/// branch (docs/agent-notes/librelinkup-api.md there).
public struct LibreLinkUpClient: Sendable {
    /// Sign-in starts here and is sent on to the account's region.
    public static let firstHost = "api-eu.libreview.io"
    /// LibreLinkUp refuses versions below its floor with status 920; raise `version` then.
    static let product = "llu.ios"
    static let version = "4.16.0"
    static let timeout: TimeInterval = 15

    /// Keeps no cookies and no cache, and gives up after 15 seconds.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        return URLSession(configuration: configuration)
    }()

    private let transport: any LibreLinkUpTransport

    public init() {
        self.init(transport: Self.session)
    }

    public init(transport: any LibreLinkUpTransport) {
        self.transport = transport
    }

    // MARK: Requests

    /// Signs in. A redirect to a regional host is followed once, and the host that answered is
    /// in the result (5.1).
    public func signIn(email: String, password: String, host: String = firstHost) async throws(LibreLinkUpError) -> LibreLinkUpSignIn {
        var host = host
        for _ in 0..<2 {
            var request = Self.request(host: host, path: "llu/auth/login")
            request.httpMethod = "POST"
            request.httpBody = try? JSONEncoder().encode(["email": email, "password": password])
            request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            let answer: Answer<SignInData> = try await send(request, unauthorised: .signInRejected)
            switch answer.status {
            case 0: break
            case 2: throw .signInRejected
            case 4: throw .accountStepPending
            default: throw .unrecognised
            }
            guard let data = answer.data else { throw .unrecognised }
            if data.redirect == true {
                // The region becomes part of a host name, so it is one label and nothing more.
                guard let region = data.region, !region.isEmpty, region.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
                    throw .unrecognised
                }
                host = "api-\(region).libreview.io"
                continue
            }
            guard let ticket = data.authTicket, let user = data.user else { throw .unrecognised }
            return LibreLinkUpSignIn(token: ticket.token, expires: Date(timeIntervalSince1970: ticket.expires), userID: user.id, host: host)
        }
        throw .unrecognised
    }

    /// The one person the account follows (5.2). `session`'s own patient identifier is not used.
    public func patient(of session: LibreLinkUpSession) async throws(LibreLinkUpError) -> String {
        let answer: Answer<[Connection]> = try await send(Self.request(host: session.host, path: "llu/connections", session: session))
        guard answer.status == 0, let people = answer.data else { throw .unrecognised }
        switch people.count {
        case 0: throw .followsNoOne
        case 1: return people[0].patientId
        default: throw .followsSeveral
        }
    }

    /// The readings the account returns: its history, then the latest measurement, each a `cgm`
    /// point (1.2). One entry that cannot be read fails all of them (3.3).
    public func graph(_ session: LibreLinkUpSession) async throws(LibreLinkUpError) -> [GlucosePoint] {
        let request = Self.request(host: session.host, path: "llu/connections/\(session.patientID)/graph", session: session)
        let answer: Answer<Graph> = try await send(request, unauthorised: .forcedSignIn)
        guard answer.status == 0, let graph = answer.data else { throw .unrecognised }
        let format = Self.timestampFormat()
        var points: [GlucosePoint] = []
        for entry in graph.graphData + [graph.connection.glucoseMeasurement].compactMap(\.self) {
            guard let time = format.date(from: entry.timestamp) else { throw .unrecognised }
            // mg/dL becomes mmol/L here and nowhere else (1.3).
            points.append(GlucosePoint(time: time, mmol: GlucoseRules.mmol(fromMgPerDl: entry.mgPerDl), provenance: .cgm, seq: nil))
        }
        return points
    }

    // MARK: Sending

    /// `product` and `version` on every request, and the token and hashed account identifier
    /// when signed in. Nothing else is set (platform 2.4).
    private static func request(host: String, path: String, session: LibreLinkUpSession? = nil) -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/" + path
        // A host or path that makes no URL gets one no server answers, and so `unreachable`.
        var request = URLRequest(url: components.url ?? URL(filePath: "/"), timeoutInterval: timeout)
        request.setValue(product, forHTTPHeaderField: "product")
        request.setValue(version, forHTTPHeaderField: "version")
        if let session {
            request.setValue("Bearer \(session.token)", forHTTPHeaderField: "Authorization")
            request.setValue(session.accountID, forHTTPHeaderField: "account-id")
        }
        return request
    }

    /// The response table of the design. `unauthorised` is what a 401 means for this request.
    private func send<Body: Decodable>(_ request: URLRequest, unauthorised: LibreLinkUpError = .unrecognised) async throws(LibreLinkUpError) -> Answer<Body> {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw .unreachable
        }
        if response.statusCode == 429 || response.statusCode == 430 || Self.isRateLimitPage(data) { throw .tooFrequent }
        if response.statusCode == 401 { throw unauthorised }
        if response.statusCode == 403, (try? JSONDecoder().decode(Answer<Empty>.self, from: data))?.status == 920 { throw .updateRequired }
        guard response.statusCode == 200, let answer = try? JSONDecoder().decode(Answer<Body>.self, from: data) else { throw .unrecognised }
        return answer
    }

    /// Cloudflare's rate-limit page, which is HTML with error 1015 whatever the status.
    private static func isRateLimitPage(_ data: Data) -> Bool {
        let text = String(decoding: data.prefix(4096), as: UTF8.self).lowercased()
        return text.contains("error code: 1015") || text.contains("error 1015")
    }

    /// `FactoryTimestamp` is UTC as `7/10/2026 1:10:00 PM`.
    private static func timestampFormat() -> DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "M/d/yyyy h:mm:ss a"
        return format
    }

    // MARK: Bodies

    private struct Answer<Body: Decodable>: Decodable {
        let status: Int
        let data: Body?

        private enum CodingKeys: CodingKey { case status, data }

        /// `data` is read only for status 0: other statuses carry other things there.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            status = try container.decode(Int.self, forKey: .status)
            data = status == 0 ? try container.decode(Body.self, forKey: .data) : nil
        }
    }

    private struct Empty: Decodable {
        init(from decoder: any Decoder) throws {}
    }

    private struct SignInData: Decodable {
        struct Ticket: Decodable {
            let token: String
            /// Seconds since 1970.
            let expires: Double
        }

        struct User: Decodable { let id: String }

        let redirect: Bool?
        let region: String?
        let authTicket: Ticket?
        let user: User?
    }

    private struct Connection: Decodable { let patientId: String }

    private struct Graph: Decodable {
        struct Entry: Decodable {
            let timestamp: String
            let mgPerDl: Double

            private enum CodingKeys: String, CodingKey {
                case timestamp = "FactoryTimestamp", mgPerDl = "ValueInMgPerDl"
            }
        }

        struct Followed: Decodable { let glucoseMeasurement: Entry? }

        let connection: Followed
        let graphData: [Entry]
    }
}
