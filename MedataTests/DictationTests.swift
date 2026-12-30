import Foundation
@testable import Medata
import Synchronization
import Testing

/// Hears what the test gives it, and `last` as the microphone closes.
actor DrivenTranscriber: Transcriber {
    nonisolated let denied: DictationObstacle? = nil
    private let last: String
    private let obstacle: DictationObstacle?
    private var pieces = AsyncStream.makeStream(of: String.self)

    init(last: String = "", obstacle: DictationObstacle? = nil) {
        (self.last, self.obstacle) = (last, obstacle)
    }

    func transcribe(listening: @MainActor @Sendable () -> Void, heard: @MainActor @Sendable (String) -> Void) async throws {
        if let obstacle { throw obstacle }
        await listening()
        for await piece in pieces.stream { await heard(piece) }
        try Task.checkCancellation()
        if !last.isEmpty { await heard(last) }
        pieces = AsyncStream.makeStream(of: String.self)
    }

    func stop() { pieces.continuation.finish() }
    func hear(_ piece: String) { pieces.continuation.yield(piece) }
}

/// A clock the test moves. A sleep on it ends once it has been moved past the sleep's end.
nonisolated final class MovedClock: Sendable {
    private let time = Mutex((now: Duration.zero, sleeping: 0))
    /// How many sleeps wait on it.
    var sleeping: Int { time.withLock { $0.sleeping } }

    func advance(by duration: Duration) { time.withLock { $0.now += duration } }

    func sleep(_ duration: Duration) async throws {
        let end = time.withLock { $0.sleeping += 1; return $0.now + duration }
        defer { time.withLock { $0.sleeping -= 1 } }
        while time.withLock({ $0.now < end }) { try await Task.sleep(for: .milliseconds(2)) }
    }
}

struct TimedOut: Error {}

/// Waits for what another task does.
@MainActor
func eventually(_ what: Comment, _ holds: () -> Bool) async throws {
    for _ in 0..<500 {
        if holds() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("timed out waiting for \(what)")
    throw TimedOut()
}

/// Dictation with a pause that ends it, as the entry sheet uses it (voice 6.1, Q21). Without one it is `NoteTests`'.
@MainActor
struct DictationTests {
    private let clock = MovedClock()
    private let transcriber = DrivenTranscriber(last: "bolus")

    private func start(pause: Duration?) async throws -> (Dictation, () -> [String]) {
        let dictation = Dictation(transcriber: transcriber, sleep: clock.sleep)
        var heard: [String] = []
        dictation.start(pause: pause) { heard.append($0) }
        try await eventually("the microphone") { dictation.state == .listening }
        return (dictation, { heard })
    }

    @Test func aPauseAfterTheLastPieceEndsIt() async throws {
        let (dictation, heard) = try await start(pause: .seconds(2))
        // Nothing has been heard, so there is no pause to run out.
        clock.advance(by: .seconds(60))
        try await Task.sleep(for: .milliseconds(50))
        #expect(dictation.state == .listening)
        #expect(clock.sleeping == 0)

        await transcriber.hear("4 units")
        try await eventually("the pause") { clock.sleeping == 1 }
        clock.advance(by: .seconds(1.9))
        try await Task.sleep(for: .milliseconds(50))
        #expect(dictation.state == .listening)
        clock.advance(by: .seconds(0.2))
        try await eventually("the end") { dictation.state == .idle }
        #expect(heard() == ["4 units", "bolus"], "what was being said as it closed is heard too")
        try await eventually("no pause left to stop the next dictation") { clock.sleeping == 0 }
    }

    @Test func aPieceWithinThePauseStartsItAgain() async throws {
        let (dictation, heard) = try await start(pause: .seconds(2))
        await transcriber.hear("a muffin")
        try await eventually("the pause") { clock.sleeping == 1 }
        clock.advance(by: .seconds(1.5))
        await transcriber.hear("and 4 units")
        try await eventually("the second piece") { heard().count == 2 }
        try await eventually("one pause") { clock.sleeping == 1 }
        clock.advance(by: .seconds(1.5))
        try await Task.sleep(for: .milliseconds(50))
        #expect(dictation.state == .listening)
        clock.advance(by: .seconds(0.6))
        try await eventually("the end") { dictation.state == .idle }
    }

    @Test func withNoPauseItEndsOnlyWhenFinished() async throws {
        let (dictation, heard) = try await start(pause: nil)
        await transcriber.hear("4 units")
        try await eventually("the words") { heard() == ["4 units"] }
        clock.advance(by: .seconds(600))
        try await Task.sleep(for: .milliseconds(50))
        #expect(dictation.state == .listening)
        #expect(clock.sleeping == 0)
        await dictation.finish()
        #expect(dictation.state == .idle)
        #expect(heard() == ["4 units", "bolus"])
    }
}
