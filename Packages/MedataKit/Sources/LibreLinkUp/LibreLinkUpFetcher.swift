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
    private let log: Log

    public init(
        client: LibreLinkUpClient, gate: RequestGate, credentials: any CredentialStore, log: Log = Log(category: "glucose"),
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.client = client
        self.gate = gate
        self.credentials = credentials
        self.log = log
        self.now = now
    }

    /// The readings the account returns; nil when no request was sent, because no session is
    /// stored, the gate refused, or the session was refused and the app has not signed in again.
    /// A 401 and a rate signal are recorded in the gate and thrown. The fetcher never signs in:
    /// that is the app's `LibreLinkUpSource`.
    ///
    /// The session is read before the gate is claimed, so a slot is spent only when a request follows.
    /// `trigger` is what made the call, for the log: one line a claim and one a request sent.
    public func fetch(_ trigger: GlucoseLog.FetchTrigger) async throws(LibreLinkUpError) -> [GlucosePoint]? {
        guard let session = try LibreLinkUpSession.read(from: credentials), !gate.needsSignIn else { return nil }
        let granted = gate.claim(now: now())
        log.info(GlucoseLog.gateClaim(granted: granted, by: trigger))
        guard granted else { return nil }
        do {
            let points = try await client.graph(session)
            log.info(GlucoseLog.fetch(trigger, failure: nil))
            return points
        } catch {
            log.info(GlucoseLog.fetch(trigger, failure: error))
            if error == .forcedSignIn { gate.recordForcedSignIn(now: now()) }
            if error == .tooFrequent { gate.recordTooFrequent() }
            throw error
        }
    }
}
