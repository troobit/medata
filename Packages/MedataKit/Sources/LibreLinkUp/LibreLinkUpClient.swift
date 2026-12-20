import CryptoKit
import Foundation
import WidgetShared

/// What goes wrong talking to LibreLinkUp (glucose design, LibreLinkUp). `Glucose` maps each case
/// to its `SourceFailure`.
public enum LibreLinkUpError: String, Error, Sendable, Equatable {
    /// The email and password were rejected (5.7).
    case signInRejected
    /// The account must accept terms or confirm its email in LibreLinkUp's own app (5.1).
    case accountStepPending
    /// The account follows no one, or more than one person (5.2).
    case followsNoOne, followsSeveral
    /// HTTP 429 or 430, or Cloudflare's rate-limit page (5.5).
    case tooFrequent
    /// HTTP 401 on a readings request: the session must be signed in again (5.4).
    case forcedSignIn
    /// LibreLinkUp refuses the client version: status 920 (5.6).
    case updateRequired
    /// Any other status, or a body that is not in the expected form (3.3).
    case unrecognised
    /// A transport error or a 15-second timeout (5.6).
    case unreachable
    /// The stored session or credentials cannot be read or written (5.6).
    case credentialsUnavailable
}

/// One request to LibreLinkUp. `URLSession` in production; a stub in tests.
public protocol LibreLinkUpTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: LibreLinkUpTransport {
    public func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await data(for: request)
    }
}

/// The LibreLinkUp follower API, as recorded on the `research` branch
/// (`docs/agent-notes/librelinkup-api.md` there). Stateless: the session is the caller's.
public struct LibreLinkUpClient: Sendable {
    /// The client LibreLinkUp is told it is talking to. LibreLinkUp raises the version it accepts
    /// about once a year; a refusal is `updateRequired`.
    static let product = "llu.ios"
    static let version = "4.16.0"
    /// Where sign-in starts; LibreLinkUp redirects an account to its region's host.
    static let firstHost = URL(string: "https://api-eu.libreview.io")!
    static let timeout: TimeInterval = 15
    /// No cookies or cache kept on disk.
    private static let session = URLSession(configuration: .ephemeral)

    private let transport: any LibreLinkUpTransport

    /// A client over an ephemeral `URLSession`.
    public init() {
        self.init(transport: Self.session)
    }

    public init(transport: any LibreLinkUpTransport) {
        self.transport = transport
    }

    // MARK: Requests

    /// Signs in, following one redirect to the account's regional host (5.1).
    public func signIn(email: String, password: String) async throws(LibreLinkUpError) -> LibreLinkUpAuth {
        var host = Self.firstHost
        for _ in 0..<2 {
            var request = Self.request(host.appending(path: "llu/auth/login"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONEncoder().encode(["email": email, "password": password])
            let response = try await decode(Envelope<SignIn>.self, from: send(request, rejection: .signInRejected))
            switch response.status {
            case 0: break
            case 2: throw .signInRejected
            case 4: throw .accountStepPending
            default: throw .unrecognised
            }
            guard let data = response.data else { throw .unrecognised }
            if data.redirect == true {
                guard let region = data.region, Self.isRegion(region), let regional = URL(string: "https://api-\(region).libreview.io") else {
                    throw .unrecognised
                }
                host = regional
                continue
            }
            guard let ticket = data.authTicket, let user = data.user else { throw .unrecognised }
            return LibreLinkUpAuth(
                token: ticket.token, expires: ticket.expires.map(Date.init(timeIntervalSince1970:)), host: host, accountID: Self.sha256(user.id)
            )
        }
        throw .unrecognised
    }

    /// The patient identifier of the one person the account follows (5.2).
    public func patient(_ auth: LibreLinkUpAuth) async throws(LibreLinkUpError) -> String {
        let request = Self.request(auth.host.appending(path: "llu/connections"), auth: auth)
        let response = try await decode(Envelope<[Connection]>.self, from: send(request, rejection: .unrecognised))
        guard response.status == 0, let people = response.data else { throw .unrecognised }
        switch people.count {
        case 0: throw .followsNoOne
        case 1: return people[0].patientId
        default: throw .followsSeveral
        }
    }

    /// The latest measurement and the history, each a `cgm` point, oldest first. One entry that
    /// does not parse fails the whole response (1.2, 1.3, 3.3).
    public func graph(_ session: LibreLinkUpSession) async throws(LibreLinkUpError) -> [GlucosePoint] {
        let url = session.auth.host.appending(path: "llu/connections").appending(path: session.patientID).appending(path: "graph")
        let response = try await decode(Envelope<Graph>.self, from: send(Self.request(url, auth: session.auth), rejection: .forcedSignIn))
        guard response.status == 0, let graph = response.data else { throw .unrecognised }
        let entries = graph.graphData + [graph.connection?.glucoseMeasurement].compactMap(\.self)
        let format = Self.factoryTimestampFormat()
        var points: [GlucosePoint] = []
        for entry in entries {
            guard let time = format.date(from: entry.factoryTimestamp), entry.mgPerDl.isFinite, entry.mgPerDl > 0 else {
                throw .unrecognised
            }
            points.append(GlucosePoint(time: time, mmol: GlucoseRules.mmol(fromMgPerDl: entry.mgPerDl), provenance: .cgm, seq: nil))
        }
        return points.sorted { $0.time < $1.time }
    }

    // MARK: Transport and responses

    /// The fixed headers, and when signed in the token and the hashed account identifier. Nothing
    /// else about the user or the device is sent (platform 2.4).
    static func request(_ url: URL, auth: LibreLinkUpAuth? = nil) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue(product, forHTTPHeaderField: "product")
        request.setValue(version, forHTTPHeaderField: "version")
        if let auth {
            request.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
            request.setValue(auth.accountID, forHTTPHeaderField: "account-id")
        }
        return request
    }

    /// The body of a successful response, or the error of the design's response table. `rejection`
    /// is what HTTP 401 means for this request.
    private func send(_ request: URLRequest, rejection: LibreLinkUpError) async throws(LibreLinkUpError) -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw .unreachable
        }
        guard let http = response as? HTTPURLResponse else { throw .unrecognised }
        if (200..<300).contains(http.statusCode) {
            return data
        }
        if http.statusCode == 429 || http.statusCode == 430 || Self.isRateLimitPage(data) {
            throw .tooFrequent
        }
        if http.statusCode == 401 {
            throw rejection
        }
        if (try? JSONDecoder().decode(Status.self, from: data))?.status == 920 {
            throw .updateRequired
        }
        throw .unrecognised
    }

    private func decode<Body: Decodable>(_ type: Envelope<Body>.Type, from data: Data) throws(LibreLinkUpError) -> Envelope<Body> {
        guard let envelope = try? JSONDecoder().decode(type, from: data) else { throw .unrecognised }
        if envelope.status == 920 {
            throw .updateRequired
        }
        return envelope
    }

    /// Cloudflare's rate-limit page, error 1015, in its HTML or plain form.
    private static func isRateLimitPage(_ data: Data) -> Bool {
        let body = String(decoding: data, as: UTF8.self).lowercased()
        return body.contains("error code: 1015") || (body.contains("cloudflare") && body.contains("1015"))
    }

    /// A region is a short lowercase name such as `eu2`, so a redirect cannot name another host.
    private static func isRegion(_ region: String) -> Bool {
        !region.isEmpty && region.count <= 8 && region.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber) }
    }

    /// `account-id`: the SHA-256 of the user identifier, in lowercase hexadecimal.
    static func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// `FactoryTimestamp` is UTC, as `7/10/2026 1:05:00 PM`.
    private static func factoryTimestampFormat() -> DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "M/d/yyyy h:mm:ss a"
        format.isLenient = false
        return format
    }
}

// MARK: Response bodies

private struct Envelope<Body: Decodable>: Decodable {
    let status: Int
    let data: Body?
}

private struct Status: Decodable {
    let status: Int
}

private struct SignIn: Decodable {
    struct Ticket: Decodable {
        let token: String
        /// Seconds since 1970.
        let expires: Double?
    }

    struct User: Decodable {
        let id: String
    }

    let redirect: Bool?
    let region: String?
    let authTicket: Ticket?
    let user: User?
}

private struct Connection: Decodable {
    let patientId: String
}

private struct Graph: Decodable {
    struct Latest: Decodable {
        let glucoseMeasurement: Measurement?
    }

    let connection: Latest?
    let graphData: [Measurement]
}

/// One reading. Only the UTC time and the value in mg/dL are read; `Value` and `GlucoseUnits`
/// are the account's display unit and are ignored.
private struct Measurement: Decodable {
    let factoryTimestamp: String
    let mgPerDl: Double

    enum CodingKeys: String, CodingKey {
        case factoryTimestamp = "FactoryTimestamp"
        case mgPerDl = "ValueInMgPerDl"
    }
}
