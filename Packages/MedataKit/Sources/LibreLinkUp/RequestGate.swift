import Foundation
import Platform
import WidgetShared

/// The one limit on LibreLinkUp readings requests that the app and the widgets share (glucose
/// 5.4, 5.5, 11.5): at most one in any 5 minutes, or in any 15 minutes in slow mode. Its state is
/// `gate.json` in `directory`; every change to it is made under an exclusive `flock` on
/// `gate.lock`, held for the read and the write only, never across a request.
public struct RequestGate: Sendable {
    static let interval: TimeInterval = 300
    static let slowInterval: TimeInterval = 900
    /// Two forced sign-ins inside this span turn on slow mode (5.5).
    static let forcedSignInSpan: TimeInterval = 3_600

    private let directory: URL
    private let log = Log(category: "glucose")

    /// `directory` is `SharedContainer.glucose`.
    public init(directory: URL) {
        self.directory = directory
    }

    /// Spends the next slot if it is open, so the caller may send one readings request. A slot is
    /// spent whether or not the request follows or succeeds. Refuses while `now` is before the
    /// last request plus the interval, which includes a last request timed in the future, and
    /// whenever the state cannot be read or written.
    public func claim(now: Date) -> Bool {
        update { state in
            if let last = state.lastRequestAt, now < last.addingTimeInterval(state.interval) {
                return false
            }
            state.lastRequestAt = now
            return true
        } ?? false
    }

    /// When the next claim can be granted: the last request plus the interval, or `now` when open.
    /// When the state cannot be read, `now` plus 5 minutes, so a caller waiting on it tries again.
    public func nextOpening(now: Date) -> Date {
        guard let state = read() else { return now.addingTimeInterval(Self.interval) }
        guard let last = state.lastRequestAt else { return now }
        return max(now, last.addingTimeInterval(state.interval))
    }

    /// LibreLinkUp forced a new sign-in; the second inside an hour turns on slow mode (5.5).
    public func recordForcedSignIn(now: Date) {
        update { state in
            state.forcedSignIns = state.forcedSignIns.filter { now.timeIntervalSince($0) <= Self.forcedSignInSpan } + [now]
            if state.forcedSignIns.count >= 2 {
                state.interval = Self.slowInterval
            }
        }
    }

    /// LibreLinkUp signalled that requests are too frequent: slow mode (5.5).
    public func recordTooFrequent() {
        update { $0.interval = Self.slowInterval }
    }

    /// Ends slow mode and forgets forced sign-ins, on connecting and disconnecting. The time of the
    /// last request stays, so the limit of 5.4 still holds across a reconnect.
    public func reset() {
        update { state in
            state.interval = Self.interval
            state.forcedSignIns = []
        }
    }

    // MARK: The file

    private struct State: Codable {
        var lastRequestAt: Date?
        var interval = RequestGate.interval
        /// The forced sign-ins of the last hour.
        var forcedSignIns: [Date] = []
    }

    private var stateFile: URL { directory.appending(path: SharedContainer.gate) }

    /// The stored state; a fresh one when there is no file or it does not decode. Nil when the
    /// file exists and cannot be read. The file is replaced atomically, so it is never half written.
    private func read() -> State? {
        let data: Data
        do {
            data = try Data(contentsOf: stateFile)
        } catch CocoaError.fileReadNoSuchFile {
            return State()
        } catch {
            log.error("gate_unreadable", .code(Self.code(error)))
            return nil
        }
        return (try? JSONDecoder().decode(State.self, from: data)) ?? State()
    }

    /// Reads, changes and writes the state under the lock. Nil when the lock cannot be taken or the
    /// state cannot be read or written; nothing is changed then.
    @discardableResult
    private func update<Result>(_ change: (inout State) -> Result) -> Result? {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            log.error("gate_unavailable", .code(Self.code(error)))
            return nil
        }
        let lock = open(directory.appending(path: SharedContainer.gateLock).path(percentEncoded: false), O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard lock >= 0 else {
            log.error("gate_lock_unavailable", .code("errno.\(errno)"))
            return nil
        }
        // Closing the descriptor releases the lock.
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else {
            log.error("gate_lock_unavailable", .code("errno.\(errno)"))
            return nil
        }
        guard var state = read() else { return nil }
        let result = change(&state)
        do {
            try SharedContainer.write(try JSONEncoder().encode(state), to: stateFile)
        } catch {
            log.error("gate_write_failed", .code(Self.code(error)))
            return nil
        }
        return result
    }

    private static func code(_ error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain).\(error.code)"
    }
}
