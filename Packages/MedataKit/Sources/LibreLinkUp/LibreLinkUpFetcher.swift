import Foundation
import Platform
import WidgetShared

/// One readings request under the shared limit. The app and the widget extension call the same
/// function, so what either sends counts for both (glucose 5.3, 5.4, 11.5).
public struct LibreLinkUpFetcher: Sendable {
    private let client: LibreLinkUpClient
    private let gate: RequestGate
    private let credentials: any CredentialStore
    private let now: @Sendable () -> Date

    public init(client: LibreLinkUpClient, gate: RequestGate, credentials: any CredentialStore, now: @escaping @Sendable () -> Date = { .now }) {
        self.client = client
        self.gate = gate
        self.credentials = credentials
        self.now = now
    }

    /// The readings the account returns; nil when no request was sent, because no session is
    /// stored or the gate refused. A 401 and a rate signal are recorded in the gate and thrown.
    /// The fetcher never signs in: that is the app's `LibreLinkUpSource`.
    ///
    /// The session is read before the gate is claimed, so a slot is spent only when a request follows.
    public func fetch() async throws(LibreLinkUpError) -> [GlucosePoint]? {
        guard let session = try LibreLinkUpSession.read(from: credentials), gate.claim(now: now()) else { return nil }
        do {
            return try await client.graph(session)
        } catch .forcedSignIn {
            gate.recordForcedSignIn(now: now())
            throw .forcedSignIn
        } catch .tooFrequent {
            gate.recordTooFrequent()
            throw .tooFrequent
        }
    }
}
