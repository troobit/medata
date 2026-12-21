import Foundation
import WidgetShared

/// The one limit on readings requests, shared by the app and the widget extension through a file
/// in the shared container, so that their requests count together (glucose 5.4, 5.5, 11.5).
public struct RequestGate: Sendable {
    /// One readings request in any 5 minutes (5.4).
    public static let interval: TimeInterval = 300
    /// One in any 15 minutes, once LibreLinkUp has signalled the rate (5.5).
    public static let slowInterval: TimeInterval = 900
    /// Two forced sign-ins inside this long are a rate signal (5.5).
    static let forcedSignInWindow: TimeInterval = 3600

    /// `gate.json`.
    struct State: Codable, Equatable {
        var lastRequestAt: Date?
        var interval: TimeInterval = RequestGate.interval
        /// The forced sign-ins of the last hour.
        var forcedSignIns: [Date] = []
        /// A readings request was answered 401 and the app has not signed in again since.
        var signInNeeded = false
    }

    private let directory: URL

    /// `directory` is `SharedContainer.glucose`.
    public init(directory: URL) {
        self.directory = directory
    }

    /// True when the caller may send one readings request now. The slot is spent by the claim,
    /// whether or not a request follows. False when the last request is less than the interval
    /// ago or is timed after `now`, or when the lock cannot be taken.
    public func claim(now: Date) -> Bool {
        locked { state in
            if let last = state.lastRequestAt, now < last + state.interval { return false }
            state.lastRequestAt = now
            return true
        } ?? false
    }

    /// When a claim will next be granted: `now` when one would be granted now. When the state
    /// cannot be read, one interval from `now`.
    public func nextOpening(now: Date) -> Date {
        locked { state in
            guard let last = state.lastRequestAt else { return now }
            return max(last + state.interval, now)
        } ?? now + Self.interval
    }

    /// A readings request was answered 401. The second inside an hour starts slow mode (5.5).
    /// No readings request follows until the app has signed in again.
    public func recordForcedSignIn(now: Date) {
        locked { state in
            state.signInNeeded = true
            state.forcedSignIns = state.forcedSignIns.filter { now.timeIntervalSince($0) < Self.forcedSignInWindow } + [now]
            if state.forcedSignIns.count >= 2 { state.interval = Self.slowInterval }
        }
    }

    /// Whether the stored session was refused and the app has not signed in again. A request sent
    /// meanwhile would be refused too, and counted as a second forced sign-in (5.5).
    public var needsSignIn: Bool {
        locked { $0.signInNeeded } ?? false
    }

    /// The app signed in again and stored the session.
    public func recordSignedIn() {
        locked { $0.signInNeeded = false }
    }

    /// LibreLinkUp signalled the request rate: slow mode (5.5).
    public func recordTooFrequent() {
        locked { $0.interval = Self.slowInterval }
    }

    /// Ends slow mode, when the user connects or disconnects (5.5). The time of the last request
    /// stays, so reconnecting does not allow a second request inside the interval (5.4).
    public func reset() {
        locked { state in
            state.interval = Self.interval
            state.forcedSignIns = []
            state.signInNeeded = false
        }
    }

    /// Runs `body` on the stored state under an exclusive lock on `gate.lock`, and stores the
    /// state if `body` changed it. The lock is held for this read and write only, never across a
    /// request. Nil when the lock cannot be opened or the state cannot be stored.
    @discardableResult
    private func locked<T>(_ body: (inout State) -> T) -> T? {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lock = open(SharedContainer.gateLock(in: directory).path(percentEncoded: false), O_CREAT | O_RDWR, 0o644)
        guard lock >= 0 else { return nil }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { return nil }
        defer { flock(lock, LOCK_UN) }

        let file = SharedContainer.gate(in: directory)
        let stored = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
        var state = stored
        let result = body(&state)
        if state != stored {
            guard let data = try? JSONEncoder().encode(state), (try? SharedContainer.write(data, to: file)) != nil else { return nil }
        }
        return result
    }
}
