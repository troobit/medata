import Foundation
@testable import Medata
import Synchronization
import Testing

/// A transcriber the test drives: it hears each piece the test says, until it is stopped.
actor SaidTranscriber: Transcriber {
    nonisolated let denied: DictationObstacle? = nil
    private let (pieces, saying) = AsyncStream.makeStream(of: String.self)

    /// Says the pieces at once, so they are heard as soon as it listens.
    init(_ pieces: String...) {
        pieces.forEach { saying.yield($0) }
    }

    nonisolated func say(_ piece: String) {
        saying.yield(piece)
    }

    func transcribe(listening: @MainActor @Sendable () -> Void, heard: @MainActor @Sendable (String) -> Void) async throws {
        await listening()
        for await piece in pieces {
            await heard(piece)
        }
        try Task.checkCancellation()
    }

    func stop() {
        saying.finish()
    }
}

/// A clock that stands still until the test moves it.
nonisolated final class MovedClock: Clock, Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration = .zero

        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
    }

    private struct Sleeper {
        var deadline: Instant
        var wake: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now = Instant()
        var sleepers: [UUID: Sleeper] = [:]
        var slept = 0
    }

    private let state = Mutex(State())

    var now: Instant { state.withLock { $0.now } }
    let minimumResolution = Duration.zero
    /// How many sleeps have begun, the ended and the cancelled included.
    var slept: Int { state.withLock { $0.slept } }
    /// How many are asleep now.
    var sleeping: Int { state.withLock { $0.sleepers.count } }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { wake in
                let begun = state.withLock { state in
                    guard !Task.isCancelled, state.now < deadline else { return false }
                    state.sleepers[id] = Sleeper(deadline: deadline, wake: wake)
                    state.slept += 1
                    return true
                }
                if !begun { wake.resume(with: Result { try Task.checkCancellation() }) }
            }
        } onCancel: {
            state.withLock { $0.sleepers.removeValue(forKey: id) }?.wake.resume(throwing: CancellationError())
        }
    }

    /// Moves the present on, and wakes whoever was to sleep no longer than that.
    func advance(by duration: Duration) {
        let woken = state.withLock { state in
            state.now = state.now.advanced(by: duration)
            let due = state.sleepers.filter { $0.value.deadline <= state.now }
            due.keys.forEach { state.sleepers[$0] = nil }
            return due.values.map(\.wake)
        }
        woken.forEach { $0.resume() }
    }
}

struct WaitTimeout: Error {}

/// Waits, for at most ten seconds, until `holds`.
@MainActor
func wait(for what: Comment, until holds: () -> Bool) async throws {
    for _ in 0..<500 {
        if holds() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("timed out waiting for \(what)")
    throw WaitTimeout()
}
