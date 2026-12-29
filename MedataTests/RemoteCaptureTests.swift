import Estimation
import Foundation
@testable import Medata
import MedataKit
import Platform
import Records
import Synchronization
import Testing

/// Remote estimation and the model host in the capture page's model (estimation 12.1, 12.4, 12.7, 12.8, 13.2 to 13.10, 15.2).
@MainActor
struct RemoteCaptureTests {
    /// Answers as it is told to, and keeps what it was sent.
    private final class Provider: RemoteEstimating {
        let reply: @Sendable (RemoteRequest, RemoteModel) async -> RemoteReply
        private let kept = Mutex<[RemoteRequest]>([])

        init(_ reply: @escaping @Sendable (RemoteRequest, RemoteModel) async -> RemoteReply) {
            self.reply = reply
        }

        var sent: [RemoteRequest] { kept.withLock { $0 } }

        func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply {
            kept.withLock { $0.append(request) }
            return await reply(request, model)
        }
    }

    private final class Records: AttemptObserver {
        private let kept = Mutex<[AttemptRecord]>([])
        var all: [AttemptRecord] { kept.withLock { $0 } }
        private let marks = Mutex<[String]>([])
        /// Each stage started, and `cancelled`.
        var told: [String] { marks.withLock { $0 } }
        func started(_ stage: String, attempt: UUID) { marks.withLock { $0.append(stage) } }
        func attemptCancelled(attempt: UUID) { marks.withLock { $0.append("cancelled") } }
        func attemptFinished(_ record: AttemptRecord) { kept.withLock { $0.append(record) } }
        func mealRecorded(attempt: UUID) {}
    }

    private struct Timeout: Error {}

    nonisolated private static let answers: @Sendable (RemoteRequest, RemoteModel) async -> RemoteReply = { request, model in
        let foods = request.foods.map { #"{"number":\#($0.number),"name":"Dal","closest":"lentils","grams":80,"carbohydrate":14}"# }.joined(separator: ",")
        let naan = #"{"name":"Naan","closest":null,"grams":50,"carbohydrate":25,"outline":[{"x":0.1,"y":0.1},{"x":0.3,"y":0.1},{"x":0.3,"y":0.2}]}"#
        return RemoteReply(outcome: .answered, body: #"{"foods":[\#(foods)],"added":[\#(naan)]}"#, reportedModel: model.modelIdentifier)
    }

    private let defaults: UserDefaults
    private let store: RemoteEstimationStore
    private let records = Records()

    init() throws {
        let suite = "remote-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        store = RemoteEstimationStore(models: AppModels.remote.models, defaults: defaults, credentials: DebugSources.MemoryCredentials())
        defaults.set(true, forKey: RemoteDefaults.isOn)
        store.setKey("a key", for: .anthropic)
    }

    /// The stub models with a segmenter that sees the food on the live view, and throws once a photo was asked for.
    private struct FailingSegmenter: ModelProvider {
        struct Segmenter: SegmenterModel {
            struct Broken: Error {}

            let standard = StubSegmenter()
            let hasPhoto: Mutexed
            var identity: ModelIdentity { standard.identity }
            var foodListVersion: String { standard.foodListVersion }
            var inputSide: Int { standard.inputSide }

            func scores(for input: LetterboxedImage) async throws -> ClassScores {
                if hasPhoto.value { throw Broken() }
                return try await standard.scores(for: input)
            }
        }

        final class Mutexed: Sendable {
            private let kept = Mutex(false)
            var value: Bool { kept.withLock { $0 } }
            func set() { kept.withLock { $0 = true } }
        }

        let hasPhoto = Mutexed()
        func segmenter() -> any SegmenterModel { Segmenter(hasPhoto: hasPhoto) }
        func depthCompletion() -> (any DepthCompletionModel)? { nil }
        func reconstruction() -> (any ReconstructionModel)? { nil }
    }

    private func model(
        _ provider: Provider, models: any ModelProvider = StubModels(), order: EstimateOrder = .default, refusing refusal: RefusalReason? = nil
    ) -> CaptureModel {
        let step = DebugCapture.Volume(refusal: refusal)
        var services = CaptureServices(
            models: models, foodDatabase: AppModels.foodDatabase, order: order, developerMode: DeveloperMode(defaults: defaults),
            remote: store, volume: { step.over(StandardVolume(models: $0, order: order, wait: $1)) }, defaults: defaults,
            makeSource: { FixedFrameSource() }
        )
        services.camera = .fixed(true)
        services.observers = AttemptObservers([records])
        services.remoteClient = { _, _ in provider }
        let model = CaptureModel(services: services)
        // As the page reads the scene phase in the foreground.
        model.sceneActive(true)
        return model
    }

    private func wait(for what: Comment, until holds: () -> Bool) async throws {
        for _ in 0..<1000 {
            if holds() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("timed out waiting for \(what)")
        throw Timeout()
    }

    /// Takes a photo and waits for the review or a refusal.
    private func capture(_ model: CaptureModel, atShutter: () -> Void = {}) async throws -> CaptureFlow.State {
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        atShutter()
        model.shutterTapped()
        try await wait(for: "the result") {
            switch model.flow.state {
            case .review, .refused: true
            default: false
            }
        }
        return model.flow.state
    }

    private func draft(_ state: CaptureFlow.State) throws -> MealDraft {
        guard case .review(let draft) = state else {
            Issue.record("not a review: \(state)")
            throw Timeout()
        }
        return draft
    }

    @Test func anAnswerIsHeldWhereTheOrderDoesNotPlaceTheModel() async throws {
        let provider = Provider(Self.answers)
        let draft = try draft(await capture(model(provider)))
        #expect(provider.sent.count == 1)
        #expect(draft.corrections.isEmpty)
        #expect(draft.heldAnswer?.foods.map(\.name) == ["Dal"])
        #expect(draft.remote?.outcome == .answered)
        #expect(draft.remote?.applied == nil)
        #expect(records.all.map(\.remote?.outcome) == [.answered])
    }

    @Test func anAnswerPlacedAboveTheChosenMethodIsApplied() async throws {
        let model = try #require(store.selected)
        let entries = [OrderEntry.remote(model.modelIdentifier, way: .whole)] + PathOrder.default.entries
        let order = EstimateOrder(version: "test", paths: [.oneView: PathOrder(entries: entries)])
        let draft = try draft(await capture(self.model(Provider(Self.answers), order: order)))
        #expect(draft.corrections.map(\.author) == [.model(identifier: model.modelIdentifier)])
        #expect(draft.heldAnswer == nil)
        #expect(draft.remote?.applied == .order)
        #expect(draft.remote?.tag == model.tag)
    }

    @Test func whileItWaitsTheStateNamesTheTagAndTheTimeoutIsTheOneAtTheTap() async throws {
        defaults.set(1, forKey: RemoteDefaults.timeout)
        let model = model(Provider { _, _ in
            try? await Task.sleep(for: .seconds(20))
            return RemoteReply(outcome: .networkError)
        })
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        // A change made after the tap is for the next capture.
        defaults.set(60, forKey: RemoteDefaults.timeout)
        let tag = try #require(store.selected).tag
        try await wait(for: "the tag") {
            if case .estimating(_, .remote(tag)) = model.flow.state { true } else { false }
        }
        #expect(model.keepsScreenOn)
        #expect(records.all.isEmpty)
        try await wait(for: "the review") { if case .review = model.flow.state { true } else { false } }
        let draft = try draft(model.flow.state)
        #expect(draft.remote?.outcome == .timeout)
        #expect(draft.corrections.isEmpty && draft.heldAnswer == nil)
    }

    @Test func aRefusalThatAllowsItIsAnsweredWithAMealWithoutMeasurements() async throws {
        let provider = Provider(Self.answers)
        let draft = try draft(await capture(model(provider, refusing: .noScale)))
        #expect(provider.sent.first?.foods.isEmpty == true)
        #expect(draft.estimate.degraded == .measurements)
        #expect(draft.estimate.foods.map(\.name) == ["Naan"])

        let failed = try await capture(model(Provider { _, _ in RemoteReply(outcome: .networkError) }, refusing: .noScale))
        #expect(failed == .refused(.reason(.noScale), heldTop: nil))
    }

    /// The meal is stored and read back like any other, its masks without a food.
    @Test func aCaptureWhoseSegmenterFailsIsAnsweredWithAMealThatIsRecorded() async throws {
        let (provider, models) = (Provider(Self.answers), FailingSegmenter())
        let draft = try draft(await capture(model(provider, models: models)) { models.hasPhoto.set() })
        #expect(provider.sent.map(\.foods) == [[]] && provider.sent.map(\.scaleAtSurface) == [nil])
        #expect(draft.estimate.degraded == .measurements && draft.estimate.models.isEmpty)
        #expect(draft.estimate.foods.map(\.name) == ["Naan"] && draft.estimate.totals.carbohydrate == 25)
        #expect(draft.estimate.tier == nil && draft.estimate.confidence == nil)
        #expect(records.all.map(\.remote?.outcome) == [.answered])

        let directory = URL.temporaryDirectory.appending(path: "remote-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try Storage(directory: directory, schema: Schema.all)
        let foods = try #require(AppModels.foodDatabase)
        let artefacts = ArtefactStore(directory: directory)
        let meals = MealStore(storage: storage, log: EventLog(storage: storage), artefacts: artefacts, foods: foods)
        let id = try await MealRecorder(storage: storage, meals: meals, artefacts: artefacts).recordMeal(draft)
        let meal = try #require(try meals.meal(id))
        #expect(meal.estimate == draft.estimate)
        #expect(meal.remote?.outcome == .answered && meal.remote?.applied == .order)
        #expect(Set(meal.estimate.top.indices) == [UInt8(FoodList.background)])
        // Meal detail draws the answer's outline, and the row has nothing to `Keep`.
        #expect(PhotoOutlines(estimate: meal.estimate).foods.isEmpty)
        let row = try #require(MealState(estimate: meal.estimate, corrections: meal.corrections, database: foods).rows.first)
        #expect(row.outline?.count == 3 && row.estimated == nil)
        #expect(row.setBy == .model(tag: try #require(store.selected).tag))
    }

    @Test func aCaptureWhoseSegmenterFailsKeepsItsErrorWhereNoAnswerComes() async throws {
        let models = FailingSegmenter()
        let failing = Provider { _, _ in RemoteReply(outcome: .refused, reason: "No credit.") }
        let state = try await capture(model(failing, models: models)) { models.hasPhoto.set() }
        #expect(failing.sent.count == 1)
        #expect(state == .refused(.error(kind: "segmenter.failed"), heldTop: nil))
    }

    @Test func nothingIsSentWithTheSwitchOffOrWithNoKeyForTheModelsProvider() async throws {
        let provider = Provider(Self.answers)
        defaults.set(false, forKey: RemoteDefaults.isOn)
        #expect(try draft(await capture(model(provider))).remote == nil)
        defaults.set(true, forKey: RemoteDefaults.isOn)
        defaults.set(try #require(store.models.models.first { $0.provider == .openai }).id, forKey: RemoteDefaults.model)
        #expect(try draft(await capture(model(provider))).remote == nil)
        #expect(provider.sent.isEmpty)
        #expect(records.all.count == 2)
    }

    @Test func closingWhileItWaitsDropsTheAnswer() async throws {
        let provider = Provider { request, model in
            try? await Task.sleep(for: .seconds(1))
            return await Self.answers(request, model)
        }
        let model = model(provider)
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the request") { !provider.sent.isEmpty }
        #expect(records.told.last == "remote")
        model.closed()
        try await Task.sleep(for: .milliseconds(1500))
        #expect(records.told.suffix(2) == ["remote", "cancelled"])
        #expect(model.flow.state == .live(awaiting: .topDown, heldTop: nil))
        #expect(records.all.isEmpty)
    }

    // MARK: the settings

    @Test func theReasonOfARefusalIsKeptUntilARequestIsAnswered() async throws {
        _ = try await capture(model(Provider { _, _ in RemoteReply(outcome: .refused, reason: "The words.") }))
        #expect(defaults.string(forKey: RemoteDefaults.lastRefusal) == "The words.")
        _ = try await capture(model(Provider { _, _ in RemoteReply(outcome: .networkError) }))
        #expect(defaults.string(forKey: RemoteDefaults.lastRefusal) == "The words.")
        _ = try await capture(model(Provider(Self.answers)))
        #expect(defaults.string(forKey: RemoteDefaults.lastRefusal) == nil)
    }

    @Test func theSettingsAtATapAreTheSelectedModelItsKeyAndTheTimeout() throws {
        let first = try #require(store.atTap())
        #expect(first.settings == RemoteSettings(isOn: true, model: try #require(store.models.selected(nil)), hasKey: true, timeout: .seconds(15)))
        #expect(first.key == "a key")
        let other = try #require(store.models.models.first { $0.provider == .openai })
        store.setKey(" another \n", for: .openai)
        defaults.set(other.id, forKey: RemoteDefaults.model)
        defaults.set(40, forKey: RemoteDefaults.timeout)
        let second = try #require(store.atTap())
        #expect(second.settings.model == other && second.settings.timeout == .seconds(40) && second.key == "another")
        store.setKey("", for: .openai)
        #expect(store.key(for: .openai) == nil)
        #expect(store.atTap() == nil)
    }

    @Test func theStatusNamesTheSelectedEntryWhileTheSwitchIsOn() throws {
        let model = try #require(store.selected)
        #expect(store.status == .on(provider: "Anthropic", modelTag: model.tag, modelName: model.displayName))
        defaults.set(false, forKey: RemoteDefaults.isOn)
        #expect(store.status == .off)
    }

    // MARK: the model host

    @Test func theModelHostIsAskedOnlyWithDeveloperModeAndItsSwitchOnAndAnAddress() {
        let model = model(Provider(Self.answers))
        defaults.set("192.168.1.5:8791", forKey: CaptureDefaults.modelHostAddress)
        #expect(model.modelHostNow() == nil)
        defaults.set(true, forKey: CaptureDefaults.modelHostOn)
        #expect(model.modelHostNow() == nil)
        model.services.developerMode.isOn = true
        #expect(model.modelHostNow() == "192.168.1.5:8791")
        defaults.set("", forKey: CaptureDefaults.modelHostAddress)
        #expect(model.modelHostNow() == nil)
    }

    @Test func aCaptureWithAModelHostUsesTheEstimatorMadeForIt() async throws {
        defaults.set(false, forKey: RemoteDefaults.isOn)
        defaults.set("192.168.1.5:8791", forKey: CaptureDefaults.modelHostAddress)
        defaults.set(true, forKey: CaptureDefaults.modelHostOn)
        let page = model(Provider(Self.answers))
        page.services.developerMode.isOn = true
        var services = page.services
        let bundled = try #require(services.estimator)
        let log = AskedLog()
        services.hostEstimator = { _, address in
            log.add(address)
            return bundled
        }
        let hosted = CaptureModel(services: services)
        hosted.sceneActive(true)
        _ = try draft(await capture(hosted))
        #expect(log.all == ["192.168.1.5:8791"])
    }

    private final class AskedLog: Sendable {
        private let kept = Mutex<[String]>([])
        var all: [String] { kept.withLock { $0 } }
        func add(_ address: String) { kept.withLock { $0.append(address) } }
    }
}
