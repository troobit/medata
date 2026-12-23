import Estimation
import Foundation
@testable import Medata
import Platform
import Synchronization
import Testing

/// The capture page's remote request with the fixed frame source, the stub models and a scripted
/// model (estimation 12.1, 12.4, 12.7, 13.7): what is read at the tap, what the review opens with,
/// and what the observers and the Remote estimation screen are given.
@MainActor
final class RemoteCaptureTests {
    private let suite = "RemoteCaptureTests-\(UUID())"
    private let defaults: UserDefaults
    private let list: RemoteModelList
    private let observed = Observed()

    nonisolated static let answer = #"{"foods":[{"number":1,"name":"Basmati rice","closest":"white_rice","grams":150,"carbohydrate":42}]}"#

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        let url = try #require(Bundle.main.url(forResource: "remote-models", withExtension: "json"))
        list = try RemoteModelList.load(Data(contentsOf: url))
    }

    deinit {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    @Test func withTheSwitchOnAndAKeyTheAnswerIsHeldForUseAndTheObserversHearOfTheRequest() async throws {
        defaults.set(true, forKey: RemoteServices.onKey)
        let remote = Remote([RemoteReply(outcome: .answered, body: Self.answer)], wait: .milliseconds(300))
        let model = make(remote, keyed: true)
        await model.appeared()
        try await until { model.shutterReady }
        model.shutterTapped()
        try await until { model.flow.state.phase == .remote(tag: "sonnet5.5") }

        let draft = try await review(model)
        #expect(remote.sends == 1)
        #expect(draft.remote?.outcome == .answered && draft.remote?.modelIdentifier == "claude-sonnet-5-5" && draft.remote?.tag == "sonnet5.5")
        #expect(draft.corrections.isEmpty, "the default order has no remote entry")
        #expect(draft.held?.way == .whole && draft.held?.answer.foods.first?.name == "Basmati rice")
        try await until { !observed.records.isEmpty }
        #expect(observed.records.first?.remote?.outcome == .answered)
    }

    @Test func withTheSwitchOffNothingIsSent() async throws {
        let remote = Remote([RemoteReply(outcome: .answered, body: Self.answer)])
        let model = make(remote, keyed: true)
        await model.appeared()
        let draft = try await review(model)
        #expect(remote.sends == 0 && draft.remote == nil && draft.held == nil)
        try await until { !observed.records.isEmpty }
        #expect(observed.records.first?.remote == nil)
    }

    @Test func withNoKeyForTheSelectedProviderNothingIsSent() async throws {
        defaults.set(true, forKey: RemoteServices.onKey)
        let remote = Remote([RemoteReply(outcome: .answered, body: Self.answer)])
        let model = make(remote, keyed: false)
        await model.appeared()
        let draft = try await review(model)
        #expect(remote.sends == 0 && draft.remote == nil)
    }

    @Test func aRefusalsReasonIsKeptUntilALaterRequestIsAnswered() async throws {
        defaults.set(true, forKey: RemoteServices.onKey)
        let remote = Remote([RemoteReply(outcome: .refused, reason: "Invalid API key"), RemoteReply(outcome: .answered, body: Self.answer)])
        let model = make(remote, keyed: true)
        await model.appeared()
        let refused = try await review(model)
        #expect(refused.remote?.outcome == .refused && refused.remote?.reason == "Invalid API key" && refused.held == nil)
        #expect(defaults.string(forKey: RemoteServices.lastRefusalKey) == "Invalid API key")

        model.send(.retake)
        let answered = try await review(model)
        #expect(answered.remote?.outcome == .answered)
        #expect(defaults.string(forKey: RemoteServices.lastRefusalKey) == nil)
        #expect(remote.sends == 2)
    }

    @Test func anInvalidAnswerShowsTheOnDeviceEstimate() async throws {
        defaults.set(true, forKey: RemoteServices.onKey)
        let model = make(Remote([RemoteReply(outcome: .answered, body: "not an answer")]), keyed: true)
        await model.appeared()
        let draft = try await review(model)
        #expect(draft.remote?.outcome == .invalid && draft.held == nil && draft.corrections.isEmpty)
        #expect(draft.estimate.foods.first?.name == "White rice")
    }

    @Test func theTimeoutIsKeptInRangeOnAStepAndIsFifteenAtFirst() {
        #expect(RemoteServices.timeout(defaults) == 15)
        for (stored, kept) in [(5, 5), (60, 60), (35, 35), (37, 35), (2, 5), (90, 60)] {
            defaults.set(stored, forKey: RemoteServices.timeoutKey)
            #expect(RemoteServices.timeout(defaults) == kept)
        }
    }

    @Test func theStatusIsTheSelectedEntrysWhileTheSwitchIsOn() throws {
        let services = services(Remote([]), keyed: false)
        #expect(services.status(on: false, modelID: nil) == .off)
        #expect(services.status(on: true, modelID: nil) == .on(provider: "Anthropic", model: "Claude Sonnet 5.5", modelTag: "sonnet5.5"))
        let openAI = try #require(list.models.first { $0.provider == .openai })
        #expect(services.status(on: true, modelID: openAI.id) == .on(provider: "OpenAI", model: openAI.displayName, modelTag: openAI.tag))
        #expect(services.status(on: true, modelID: "retired") == services.status(on: true, modelID: nil))
    }

    // MARK: Support

    private func services(_ remote: Remote, keyed: Bool) -> RemoteServices {
        let credentials = Keys()
        if keyed { try? credentials.set("test-key", for: .remoteAnthropic) }
        return RemoteServices(list: list, credentials: credentials, client: { _, _ in remote })
    }

    private func make(_ remote: Remote, keyed: Bool) -> CaptureModel {
        var services = CaptureServices.load(
            models: .success(StubModels()), developerMode: DeveloperMode(defaults: defaults), remote: services(remote, keyed: keyed)
        )
        services.observers = AttemptObservers([observed])
        return CaptureModel(services: services, source: FixedFrameSource(options: FixedFrameSource.Options()), defaults: defaults)
    }

    /// Waits for the shutter to be ready where the camera shows, taps it and gives the draft the
    /// review opens with.
    private func review(_ model: CaptureModel) async throws -> MealDraft {
        if case .live = model.flow.state {
            try await until { model.shutterReady }
            model.shutterTapped()
        }
        try await until { if case .review = model.flow.state { true } else { false } }
        guard case .review(let draft) = model.flow.state else { throw TimedOut() }
        return draft
    }

    /// Waits up to 20 seconds for `condition`, which the main actor checks every 10 ms.
    private func until(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw TimedOut() }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private struct TimedOut: Error {}

    /// Gives `replies` in order after `wait`, then network errors, and counts its sends.
    private nonisolated final class Remote: RemoteEstimating {
        private let replies: Mutex<[RemoteReply]>
        private let count = Mutex(0)
        private let wait: Duration

        init(_ replies: [RemoteReply], wait: Duration = .zero) {
            self.replies = Mutex(replies)
            self.wait = wait
        }

        var sends: Int { count.withLock { $0 } }

        func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply {
            count.withLock { $0 += 1 }
            try? await Task.sleep(for: wait)
            var reply = replies.withLock { $0.isEmpty ? RemoteReply(outcome: .networkError) : $0.removeFirst() }
            reply.reportedModel = model.modelIdentifier
            return reply
        }
    }

    private nonisolated final class Keys: CredentialStore {
        private let secrets = Mutex<[CredentialKey: String]>([:])

        func set(_ secret: String, for key: CredentialKey) throws { secrets.withLock { $0[key] = secret } }
        func get(_ key: CredentialKey) throws -> String? { secrets.withLock { $0[key] } }
        func delete(_ key: CredentialKey) throws { _ = secrets.withLock { $0.removeValue(forKey: key) } }
    }

    /// The attempt records the observers were given.
    private nonisolated final class Observed: AttemptObserver {
        private let kept = Mutex<[AttemptRecord]>([])

        var records: [AttemptRecord] { kept.withLock { $0 } }

        func attemptFinished(_ record: AttemptRecord) throws { kept.withLock { $0.append(record) } }
        func mealRecorded(attempt: UUID) throws {}
    }
}

private extension CaptureFlow.State {
    /// The estimating phase, where the flow is estimating.
    var phase: EstimatingPhase? {
        if case .estimating(let estimating) = self { estimating.phase } else { nil }
    }
}
