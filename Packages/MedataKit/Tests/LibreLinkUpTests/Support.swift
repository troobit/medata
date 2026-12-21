import Foundation
import Platform
import Synchronization
import Testing
import WidgetShared
@testable import LibreLinkUp

/// 2027-01-15 08:00:00 UTC, a whole minute.
let base = Date(timeIntervalSince1970: 1_800_000_000)

/// A transport that answers each request with the next queued response and keeps what was sent.
final class StubTransport: LibreLinkUpTransport {
    enum Answer {
        case response(status: Int, body: String)
        case failure(any Error & Sendable)
    }

    private struct State {
        var answers: [Answer] = []
        var requests: [URLRequest] = []
    }

    private let state = Mutex(State())

    /// Every request sent, in order.
    var requests: [URLRequest] { state.withLock { $0.requests } }

    func queue(_ body: String, status: Int = 200) {
        state.withLock { $0.answers.append(.response(status: status, body: body)) }
    }

    func queue(failure: any Error & Sendable) {
        state.withLock { $0.answers.append(.failure(failure)) }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let answer = state.withLock { state -> Answer? in
            state.requests.append(request)
            return state.answers.isEmpty ? nil : state.answers.removeFirst()
        }
        switch answer {
        case .response(let status, let body):
            let url = request.url ?? URL(filePath: "/")
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) ?? HTTPURLResponse())
        case .failure(let error):
            throw error
        case nil:
            throw URLError(.badServerResponse)
        }
    }
}

/// Credentials held in memory: the Keychain needs the app's entitlements.
final class MemoryCredentials: CredentialStore {
    private struct State {
        var secrets: [CredentialKey: String] = [:]
        var unreadable = false
    }

    private let state = Mutex(State())

    /// Makes every `get` throw, as the Keychain does before the first unlock.
    var unreadable: Bool {
        get { state.withLock { $0.unreadable } }
        set { state.withLock { $0.unreadable = newValue } }
    }

    func set(_ secret: String, for key: CredentialKey) throws {
        state.withLock { $0.secrets[key] = secret }
    }

    func get(_ key: CredentialKey) throws -> String? {
        try state.withLock {
            if $0.unreadable { throw CocoaError(.fileReadNoPermission) }
            return $0.secrets[key]
        }
    }

    func delete(_ key: CredentialKey) throws {
        state.withLock { $0.secrets[key] = nil }
    }
}

/// A directory of its own for one test, removed when the test ends.
final class TemporaryDirectory {
    let url = FileManager.default.temporaryDirectory.appending(path: "LibreLinkUpTests-\(UUID())", directoryHint: .isDirectory)

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

/// A clock a test moves.
final class TestClock: Sendable {
    private let time = Mutex(base)

    var now: Date {
        get { time.withLock { $0 } }
        set { time.withLock { $0 = newValue } }
    }

    func advance(_ seconds: TimeInterval) {
        time.withLock { $0 += seconds }
    }
}

// MARK: Recorded responses, in the form of the `research` branch (docs/agent-notes/librelinkup-api.md)

enum Recorded {
    static let signIn = """
        {
          "status": 0,
          "data": {
            "user": { "id": "user-1234" },
            "authTicket": { "token": "jwt-token", "expires": 1795000000, "duration": 15552000000 }
          }
        }
        """
    static let redirect = """
        { "status": 0, "data": { "redirect": true, "region": "eu2" } }
        """
    static let accountStep = """
        { "status": 4, "data": { "step": { "type": "tou", "componentName": "AcceptDocument" } } }
        """
    static let rejected = """
        { "status": 2, "error": { "message": "notAuthenticated" } }
        """
    static let versionFloor = """
        { "status": 920, "data": { "minimumVersion": "4.17.0" } }
        """
    static let cloudflare = """
        <html><head><title>Access denied | api-eu.libreview.io used Cloudflare to restrict access</title></head>
        <body><h1>Error 1015</h1><p>You are being rate limited</p><span>error code: 1015</span></body></html>
        """

    static func connections(_ patients: [String]) -> String {
        let people = patients.map { """
            { "patientId": "\($0)", "firstName": "A", "lastName": "B" }
            """ }
        return """
            { "status": 0, "data": [\(people.joined(separator: ","))] }
            """
    }

    static func entry(_ timestamp: String, _ value: String) -> String {
        """
        { "FactoryTimestamp": "\(timestamp)", "Timestamp": "\(timestamp)", "ValueInMgPerDl": \(value), "Value": 6.0, "GlucoseUnits": 0, "isHigh": false, "isLow": false }
        """
    }

    static func graph(latest: String?, history: [String]) -> String {
        """
        {
          "status": 0,
          "data": {
            "connection": { "patientId": "patient-1", "glucoseMeasurement": \(latest ?? "null") },
            "graphData": [\(history.joined(separator: ","))]
          }
        }
        """
    }

    /// 13:00 and 13:05 in the history and 13:10 as the latest, UTC on 10 July 2026.
    static let graph = graph(
        latest: entry("7/10/2026 1:10:00 PM", "108"),
        history: [entry("7/10/2026 1:00:00 PM", "100"), entry("7/10/2026 1:05:00 PM", "104")]
    )
}

let session = LibreLinkUpSession(
    token: "jwt-token", expires: Date(timeIntervalSince1970: 1_795_000_000), host: "api-eu2.libreview.io",
    accountID: LibreLinkUpSignIn.accountID(forUser: "user-1234"), patientID: "patient-1"
)

func utc(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: text) ?? .distantPast
}

/// The lines written through `log`, in order, as well as to the system log (glucose task 19).
final class LogLines: Sendable {
    private let recorded = Mutex<[(level: Log.Level, line: String)]>([])

    /// A `glucose` log whose lines are kept here.
    var log: Log {
        Log(category: "glucose") { level, line in
            self.recorded.withLock { $0.append((level, line)) }
        }
    }

    /// Every line, at any level.
    var all: [String] {
        recorded.withLock { $0.map(\.line) }
    }

    /// The lines of `event` written at `info`, in order.
    func info(_ event: String) -> [String] {
        recorded.withLock { $0 }
            .filter { $0.level == .info && ($0.line == "event=\(event)" || $0.line.hasPrefix("event=\(event) ")) }
            .map(\.line)
    }

    /// Records an issue for each line that holds anything but an event and `count`, `ms`, `flag` and
    /// `code` fields: such a line can carry no reading, no time of a reading and no account detail
    /// (platform 2.5).
    func expectFieldsOnly(sourceLocation: SourceLocation = #_sourceLocation) {
        for line in all {
            let fieldsOnly = line.wholeMatch(of: #/event=[a-z_]+( (count|ms)=-?[0-9]+| flag=(true|false)| code=[A-Za-z0-9_.]+)*/#) != nil
            #expect(fieldsOnly, "\(line)", sourceLocation: sourceLocation)
        }
    }
}
