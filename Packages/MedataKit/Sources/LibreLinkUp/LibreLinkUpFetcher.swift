import Foundation
import Platform
import WidgetShared

/// One readings request: claim the gate, read the session, request `graph`, return the points
/// (glucose design, LibreLinkUp). The app and the widget extension call the same function, so
/// their requests count together (5.4, 11.5). It never signs in; signing in again after a forced
/// sign-in is the app's `LibreLinkUpSource`.
public struct LibreLinkUpFetcher: Sendable {
    /// What a fetch came to when it did not fail.
    public enum Outcome: Sendable, Equatable {
        /// The gate refused: a request was sent too recently. Nothing was sent.
        case refused
        /// No session is stored. The slot is spent and nothing was sent.
        case signedOut
        /// The latest measurement and the history, oldest first.
        case fetched([GlucosePoint])
    }

    private let client: LibreLinkUpClient
    private let gate: RequestGate
    private let credentials: any CredentialStore
    private let log: Log

    public init(
        client: LibreLinkUpClient = LibreLinkUpClient(), gate: RequestGate, credentials: any CredentialStore = Credentials(),
        log: Log = Log(category: "glucose")
    ) {
        self.client = client
        self.gate = gate
        self.credentials = credentials
        self.log = log
    }

    /// Sends one `graph` request if the gate grants a slot. A 401 is recorded in the gate as a
    /// forced sign-in and a rate signal as too frequent (5.5); either is thrown, and no second
    /// request is sent. Logs the claim with its caller, the app or a widget, and the fetch with
    /// its trigger and what it came to.
    public func fetch(now: Date = .now, trigger: ReadTrigger) async throws(LibreLinkUpError) -> Outcome {
        let granted = gate.claim(now: now)
        log.info("gate_claim", .code(trigger == .widget ? "widget" : "app"), .flag(granted))
        do {
            let outcome = try await request(granted: granted, now: now)
            log.info("librelinkup_fetch", .code(trigger.rawValue), .code(outcome.code))
            return outcome
        } catch {
            log.info("librelinkup_fetch", .code(trigger.rawValue), .code(error.rawValue))
            throw error
        }
    }

    private func request(granted: Bool, now: Date) async throws(LibreLinkUpError) -> Outcome {
        guard granted else { return .refused }
        guard let session = try LibreLinkUpSession.load(from: credentials) else { return .signedOut }
        do {
            return .fetched(try await client.graph(session))
        } catch .forcedSignIn {
            gate.recordForcedSignIn(now: now)
            throw .forcedSignIn
        } catch .tooFrequent {
            gate.recordTooFrequent()
            throw .tooFrequent
        }
    }
}

extension LibreLinkUpFetcher.Outcome {
    /// The outcome as the fetch's log line names it.
    var code: String {
        switch self {
        case .refused: "refused"
        case .signedOut: "signedOut"
        case .fetched: "fetched"
        }
    }
}
