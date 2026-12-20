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

    public init(client: LibreLinkUpClient = LibreLinkUpClient(), gate: RequestGate, credentials: any CredentialStore = Credentials()) {
        self.client = client
        self.gate = gate
        self.credentials = credentials
    }

    /// Sends one `graph` request if the gate grants a slot. A 401 is recorded in the gate as a
    /// forced sign-in and a rate signal as too frequent (5.5); either is thrown, and no second
    /// request is sent.
    public func fetch(now: Date = .now) async throws(LibreLinkUpError) -> Outcome {
        guard gate.claim(now: now) else { return .refused }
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
