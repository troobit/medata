import Foundation
import Synchronization
import Testing
@testable import Estimation

/// A `RemoteEstimating` that gives `reply` after `delay`, carrying on through a cancellation where
/// `ignoresCancellation`, and counts its sends.
final class ScriptedRemote: RemoteEstimating {
    private let reply: RemoteReply
    private let delay: Duration
    private let ignoresCancellation: Bool
    private let state = Mutex((sends: 0, cancelled: false))

    init(_ reply: RemoteReply, after delay: Duration = .zero, ignoresCancellation: Bool = false) {
        self.reply = reply
        self.delay = delay
        self.ignoresCancellation = ignoresCancellation
    }

    var sends: Int { state.withLock { $0.sends } }
    var sawCancellation: Bool { state.withLock { $0.cancelled } }

    func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply {
        state.withLock { $0.sends += 1 }
        if ignoresCancellation {
            await Uncancellable.wait(delay)
        } else {
            do {
                try await Task.sleep(for: delay)
            } catch {
                state.withLock { $0.cancelled = true }
                return RemoteReply(outcome: .networkError)
            }
        }
        return reply
    }
}

enum Runs {
    static let model = RemoteModel(
        id: "anthropic-sonnet-5-5", provider: .anthropic, modelIdentifier: "claude-sonnet-5-5", displayName: "Claude Sonnet 5.5",
        tag: "sonnet5.5", isDefault: true
    )
    static let answer = #"{"foods":[{"number":1,"name":"Basmati rice","closest":"white_rice","grams":150,"carbohydrate":42}]}"#
    static let attempt = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00CF4FC964FF")!

    static func request() -> RemoteRequest {
        RemoteRequest(
            wordingVersion: RemoteRequest.currentWording, instructions: "Instructions", image: Data([0xFF, 0xD8, 0xFF, 0xD9]),
            path: .oneView, foods: [NumberedVolume(number: 1, volume: 200)], scaleAtSurface: 0.84
        )
    }

    static func answered(_ body: String = answer) -> RemoteReply {
        RemoteReply(outcome: .answered, body: body, reportedModel: model.modelIdentifier, inputTokens: 1520, outputTokens: 210)
    }

    static func settings(on: Bool = true, hasKey: Bool = true) -> RemoteSettings {
        RemoteSettings(on: on, model: model, timeout: .seconds(15), hasKey: hasKey)
    }
}

@Suite("Remote runner")
struct RemoteRunnerTests {
    let estimate = EstimateOutcome.estimate(Estimates.make([(Scores.rice, 200)]))

    @Test("Due only with the switch on, a key stored, and an estimate or a refusal that allows a request")
    func due() {
        #expect(RemoteRunner.due(settings: Runs.settings(), outcome: estimate))
        #expect(RemoteRunner.due(settings: Runs.settings(), outcome: .refused(.noScale, partial: nil)))
        #expect(!RemoteRunner.due(settings: Runs.settings(on: false), outcome: estimate))
        #expect(!RemoteRunner.due(settings: Runs.settings(hasKey: false), outcome: estimate))
        for reason in RefusalReason.allCases where !reason.allowsRemoteWithoutVolumes {
            #expect(!RemoteRunner.due(settings: Runs.settings(), outcome: .refused(reason, partial: nil)))
        }
        #expect(!RemoteRunner.due(settings: Runs.settings(), outcome: .failed(kind: nil)))
    }

    @Test("The record holds the provider, the exact identifier, the tag, the wording, the times, the tokens, the answer and the outcome")
    func record() async {
        let lines = LogLines()
        let remote = ScriptedRemote(Runs.answered())
        let runner = RemoteRunner(estimating: remote, log: lines.log, now: { Captures.at })
        let result = await runner.run(Runs.request(), to: Runs.model, timeout: .seconds(60), attempt: Runs.attempt)
        let record = result.record
        #expect(record.provider == "anthropic" && record.modelIdentifier == "claude-sonnet-5-5" && record.tag == "sonnet5.5")
        #expect(record.wordingVersion == "1" && record.sentAt == Captures.at && record.duration >= 0 && record.duration < 60_000)
        #expect(record.inputTokens == 1520 && record.outputTokens == 210)
        #expect(record.answer == Runs.answer && record.outcome == .answered)
        #expect(record.applied == nil && record.way == nil && record.reason == nil)
        #expect(result.answer?.foods.first?.name == "Basmati rice")
        #expect(remote.sends == 1)
        let stages = lines.all.filter { $0.contains("code=remote") }
        #expect(stages.count == 2 && stages[0].hasPrefix("event=stage.start") && stages[1].hasPrefix("event=stage.end"))
    }

    @Test("An answered reply whose text is not a valid answer is invalid, and its text is kept")
    func invalid() async {
        let remote = ScriptedRemote(Runs.answered(#"{"foods":[]}"#))
        let result = await RemoteRunner(estimating: remote, log: LogLines().log).run(
            Runs.request(), to: Runs.model, timeout: .seconds(60), attempt: Runs.attempt
        )
        #expect(result.record.outcome == .invalid && result.record.answer == #"{"foods":[]}"# && result.answer == nil)
    }

    @Test("A failed send is sent once, not again, and its outcome recorded; a refusal keeps the provider's reason")
    func noRetry() async {
        for reply in [RemoteReply(outcome: .networkError), RemoteReply(outcome: .rateLimited), RemoteReply(outcome: .refused, reason: "Invalid key")] {
            let remote = ScriptedRemote(reply)
            let result = await RemoteRunner(estimating: remote, log: LogLines().log).run(
                Runs.request(), to: Runs.model, timeout: .seconds(60), attempt: Runs.attempt
            )
            #expect(remote.sends == 1)
            #expect(result.record.outcome == reply.outcome && result.answer == nil)
            #expect(result.record.reason == (reply.outcome == .refused ? "Invalid key" : nil))
        }
    }

    @Test("At the timeout the send is cancelled and the outcome is timeout")
    func timeout() async {
        let remote = ScriptedRemote(Runs.answered(), after: .seconds(300))
        let result = await RemoteRunner(estimating: remote, log: LogLines().log).run(
            Runs.request(), to: Runs.model, timeout: .milliseconds(100), attempt: Runs.attempt
        )
        #expect(result.record.outcome == .timeout && result.record.answer == nil && result.answer == nil)
        // Far from the send's own time, and wide enough for a machine too busy to run a timer promptly.
        #expect(result.record.duration < 60_000)
        let end = ContinuousClock.now + .seconds(60)
        while !remote.sawCancellation, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(remote.sawCancellation && remote.sends == 1)
    }

    @Test("A send that carries on after the timeout does not hold the wait, and its reply is dropped")
    func lateReplyDropped() async {
        let remote = ScriptedRemote(Runs.answered(), after: .seconds(120), ignoresCancellation: true)
        let start = ContinuousClock.now
        let result = await RemoteRunner(estimating: remote, log: LogLines().log).run(
            Runs.request(), to: Runs.model, timeout: .milliseconds(100), attempt: Runs.attempt
        )
        #expect(ContinuousClock.now - start < .seconds(60))
        #expect(result.record.outcome == .timeout && result.answer == nil)
    }

    @Test("The timeout given is the one kept: the same reply is answered within a longer one")
    func timeoutGiven() async {
        let short = await RemoteRunner(estimating: ScriptedRemote(Runs.answered(), after: .milliseconds(200)), log: LogLines().log).run(
            Runs.request(), to: Runs.model, timeout: .milliseconds(50), attempt: Runs.attempt
        )
        let long = await RemoteRunner(estimating: ScriptedRemote(Runs.answered(), after: .milliseconds(200)), log: LogLines().log).run(
            Runs.request(), to: Runs.model, timeout: .seconds(60), attempt: Runs.attempt
        )
        #expect(short.record.outcome == .timeout && long.record.outcome == .answered)
    }
}
