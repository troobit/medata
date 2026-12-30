import Foundation
@testable import Medata
import Testing

/// The pause that ends listening (voice 6.1; design, Dictation on the entry sheet).
@MainActor
struct DictationTests {
    private let transcriber = SaidTranscriber()
    private let clock = MovedClock()
    private let dictation: Dictation

    init() {
        dictation = Dictation(transcriber: transcriber, clock: clock)
    }

    /// Long enough for anything a moved clock woke to have run.
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(200))
    }

    private func listen(pause: Duration?) async throws -> Heard {
        let heard = Heard()
        dictation.start(pause: pause) { heard.pieces.append($0) }
        try await wait(for: "the microphone") { dictation.state == .listening }
        return heard
    }

    private final class Heard {
        var pieces: [String] = []
    }

    @Test func withAPauseListeningEndsThatLongAfterTheLastPieceAndNotBeforeAFirst() async throws {
        let heard = try await listen(pause: .seconds(2))
        // Silence before the first piece ends nothing, however long.
        clock.advance(by: .seconds(60))
        try await settle()
        #expect(dictation.state == .listening)
        #expect(clock.slept == 0)

        transcriber.say("4 units")
        try await wait(for: "the pause to begin") { clock.sleeping == 1 }
        clock.advance(by: .milliseconds(1900))
        try await settle()
        #expect(dictation.state == .listening)

        clock.advance(by: .milliseconds(100))
        try await wait(for: "listening to end") { dictation.state == .idle }
        #expect(heard.pieces == ["4 units"])
    }

    @Test func withNoPauseListeningEndsOnlyAtFinish() async throws {
        let heard = try await listen(pause: nil)
        transcriber.say("4 units")
        try await wait(for: "the piece") { heard.pieces == ["4 units"] }
        clock.advance(by: .seconds(600))
        try await settle()
        #expect(dictation.state == .listening)
        #expect(clock.slept == 0)

        await dictation.finish()
        #expect(dictation.state == .idle)
    }

    @Test func aPieceHeardWithinThePauseStartsItAgain() async throws {
        let heard = try await listen(pause: .seconds(2))
        transcriber.say("a muffin")
        try await wait(for: "the pause to begin") { clock.sleeping == 1 }
        clock.advance(by: .milliseconds(1500))
        transcriber.say("and 4 units bolus")
        try await wait(for: "the pause to begin again") { clock.slept == 2 && clock.sleeping == 1 }

        // Two seconds after the first piece, and half a second after the second.
        clock.advance(by: .milliseconds(500))
        try await settle()
        #expect(dictation.state == .listening)

        clock.advance(by: .milliseconds(1500))
        try await wait(for: "listening to end") { dictation.state == .idle }
        #expect(heard.pieces == ["a muffin", "and 4 units bolus"])
    }

    @Test func dictationCanBeUsedAgainAfterAPauseEndedIt() async throws {
        let first = try await listen(pause: .seconds(2))
        transcriber.say("one")
        try await wait(for: "the pause to begin") { clock.sleeping == 1 }
        clock.advance(by: .seconds(2))
        try await wait(for: "listening to end") { dictation.state == .idle }
        #expect(first.pieces == ["one"])
        #expect(clock.sleeping == 0)
    }
}
