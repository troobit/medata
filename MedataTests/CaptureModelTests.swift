import Estimation
import Foundation
@testable import Medata
import Platform
import Synchronization
import Testing
import Training

/// The capture page's model over the fixed frame source (estimation tasks 16 and 17): the camera's
/// life, the torch, the shutter's log trail, and what the page shows of a refusal.
@MainActor
struct CaptureModelTests {
    /// The log lines a model and its estimator write.
    private final class Lines: Sendable {
        private let lines = Mutex<[String]>([])

        var all: [String] { lines.withLock { $0 } }
        func add(_ line: String) { lines.withLock { $0.append(line) } }
    }

    private struct Timeout: Error {}

    private let defaults: UserDefaults
    private let lines = Lines()

    init() throws {
        let suite = "capture-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    /// A model whose scene is active, as the page reads the scene phase in the foreground. With
    /// `active` nothing it has been told nothing of the scene.
    private func model(
        source: FixedFrameSource = FixedFrameSource(), models: (any ModelProvider)? = StubModels(), camera: CameraAccess = .fixed(true),
        volume: DebugCapture.Volume? = nil, observers: [any AttemptObserver] = [], active: Bool? = true
    ) -> CaptureModel {
        let lines = lines
        let log = Log(category: "Capture") { level, line in if level != .debug { lines.add(line) } }
        var services = CaptureServices(
            models: models, foodDatabase: AppModels.foodDatabase, order: .default, developerMode: DeveloperMode(defaults: defaults),
            volume: volume.map { step in { @Sendable models, wait in step.over(StandardVolume(models: models, order: .default, wait: wait, log: log)) } },
            defaults: defaults, log: log,
            makeSource: { source }
        )
        services.camera = camera
        services.observers = AttemptObservers(observers, log: log)
        let model = CaptureModel(services: services)
        if let active { model.sceneActive(active) }
        return model
    }

    private func wait(for what: Comment, until holds: () -> Bool) async throws {
        for _ in 0..<500 {
            if holds() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("timed out waiting for \(what)")
        throw Timeout()
    }

    private func isReview(_ model: CaptureModel) -> Bool {
        if case .review = model.flow.state { true } else { false }
    }

    private func refusal(_ model: CaptureModel) -> Refusal? {
        if case .refused(let refusal, _) = model.flow.state { refusal } else { nil }
    }

    private let live = CaptureFlow.State.live(awaiting: .topDown, heldTop: nil)

    // MARK: the camera's life

    @Test func theSessionGenerationRisesOnEveryStart() async throws {
        let source = FixedFrameSource()
        let model = model(source: source)
        #expect(source.sessionGeneration == 0)
        await model.appeared()
        #expect(source.sessionGeneration == 1)
        model.sceneActive(false)
        model.sceneActive(true)
        try await wait(for: "the camera") { model.cameraState == .running }
        #expect(source.sessionGeneration == 2)
        model.closed()
        await model.appeared()
        #expect(source.sessionGeneration == 3)
    }

    @Test func theCameraRunsOnlyWhileThePageIsPresentedAndTheSceneIsActive() async throws {
        let source = FixedFrameSource()
        let model = model(source: source)
        #expect(!source.isRunning)
        await model.appeared()
        #expect(source.isRunning)
        #expect(model.cameraState == .running)
        model.closed()
        #expect(!source.isRunning)
        #expect(model.cameraState == .stopped)
        // The scene becoming active with the page closed starts nothing.
        model.sceneActive(false)
        model.sceneActive(true)
        #expect(model.cameraState == .stopped)
        #expect(!source.isRunning)
    }

    @Test func aPageThatAppearsBeforeTheSceneIsActiveStartsTheCameraOnceItIs() async throws {
        let source = FixedFrameSource()
        let model = model(source: source, active: false)
        await model.appeared()
        #expect(!source.isRunning)
        #expect(source.sessionGeneration == 0)
        #expect(model.cameraState == .stopped)

        model.sceneActive(true)
        try await wait(for: "the camera") { model.cameraState == .running }
        #expect(source.sessionGeneration == 1)
        try await wait(for: "the shutter") { model.shutterEnabled }
        #expect(source.sessionGeneration == 1)
    }

    @Test func aModelToldNothingOfTheSceneStartsNothing() async throws {
        let source = FixedFrameSource()
        let model = model(source: source, active: nil)
        await model.appeared()
        #expect(model.cameraState == .stopped)
        #expect(!source.isRunning)
        #expect(source.sessionGeneration == 0)
    }

    @Test func theCameraWaitsForTheAnswerToCameraAccess() async throws {
        for granted in [true, false] {
            let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
            let access = CameraAccess(state: { .undetermined }, request: { await answers.first { _ in true } ?? false })
            let source = FixedFrameSource()
            let model = model(source: source, camera: access, active: false)
            let appearing = Task { await model.appeared() }
            try await wait(for: "the page") { model.source != nil }
            model.sceneActive(true)
            try await Task.sleep(for: .milliseconds(100))
            #expect(model.cameraState == .stopped)
            #expect(source.sessionGeneration == 0)

            answer.yield(granted)
            await appearing.value
            #expect(source.isRunning == granted)
            #expect(model.cameraState == (granted ? .running : .stopped))
            #expect(model.flow.state == (granted ? live : .denied))
        }
    }

    @Test func aStartThatReturnsAfterThePageClosedOrTheSceneLeftIsPaused() async throws {
        for leave in [{ (model: CaptureModel) in model.closed() }, { $0.sceneActive(false) }] {
            let source = FixedFrameSource()
            let model = model(source: source, active: false)
            await model.appeared()
            // The start has been asked for, and has not returned.
            model.sceneActive(true)
            #expect(model.cameraState == .starting)
            leave(model)
            #expect(model.cameraState == .stopped)
            try await Task.sleep(for: .milliseconds(200))
            #expect(model.cameraState == .stopped)
            #expect(!source.isRunning)
        }
    }

    @Test func anEstimateGoesOnWhileTheSceneIsInactiveAndIsAbandonedInTheBackground() async throws {
        for background in [false, true] {
            let model = model(volume: DebugCapture.Volume(slow: true))
            await model.appeared()
            try await wait(for: "the shutter") { model.shutterEnabled }
            model.shutterTapped()
            try await wait(for: "the photo") { if case .estimating(.some, _) = model.flow.state { true } else { false } }
            model.sceneActive(false)
            #expect(model.cameraState == .stopped)
            if background {
                model.leftForeground()
                #expect(model.flow.state == live)
                #expect(model.heldTop == nil)
                model.sceneActive(true)
                // The abandoned estimate's result changes nothing when it arrives.
                try await Task.sleep(for: .seconds(4))
                #expect(model.flow.state == live)
            } else {
                model.sceneActive(true)
                #expect(model.holdsWork)
                try await wait(for: "the review") { isReview(model) }
            }
        }
    }

    @Test func leavingTheForegroundPausesInTheSameTurnAndDropsAHeldTopDownPhoto() async throws {
        defaults.set(CapturePath.twoView.rawValue, forKey: CaptureDefaults.path)
        let source = FixedFrameSource()
        let model = model(source: source)
        await model.appeared()
        #expect(model.path == .twoView)
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the top-down photo") { model.flow.awaiting == .oblique }
        #expect(model.heldTop != nil)

        model.sceneActive(false)
        #expect(!source.isRunning)
        #expect(model.flow.state == live)
        #expect(model.heldTop == nil)
    }

    @Test func returningToTheForegroundGivesFramesAgain() async throws {
        let model = model()
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.sceneActive(false)
        model.sceneActive(true)
        // Tracking is to be established again, and food seen again, before the shutter is.
        #expect(model.tracking == .initialising)
        #expect(!model.shutterEnabled)
        try await wait(for: "frames after the return") { model.shutterEnabled }
        #expect(model.tracking == .established)
    }

    @Test func theLiveViewReadsTheFixedFramesTiltAndDistance() async throws {
        let model = model()
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        #expect(abs(model.tilt) < 1e-6)
        #expect(abs(model.deviation.across) < 1e-6 && abs(model.deviation.along) < 1e-6)
        // The median depth over the food: the dome is up to 30 mm above a surface 350 mm away.
        let distance = try #require(model.distance)
        #expect((320...350).contains(distance))
        #expect(model.status == nil)

        let tilted = self.model(source: FixedFrameSource(tilt: 10))
        await tilted.appeared()
        try await wait(for: "tracking") { tilted.tracking == .established }
        #expect(abs(tilted.tilt - 10) < 0.1)
        #expect(abs(tilted.deviation.along - 10) < 0.1 && abs(tilted.deviation.across) < 0.1)
    }

    @Test func theLevelReadsTheDeviationFromTheAwaitedPhotosTarget() async throws {
        defaults.set(CapturePath.twoView.rawValue, forKey: CaptureDefaults.path)
        let model = model()
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        #expect(abs(model.deviation.along) < 1e-6)
        model.shutterTapped()
        try await wait(for: "the top-down photo") { model.flow.awaiting == .oblique }
        // The fixed frame still looks straight down, 25° short of the oblique target.
        try await wait(for: "the oblique target") { abs(model.deviation.along + 25) < 1e-6 }
        #expect(!Level.onTarget(model.deviation))
    }

    // MARK: the torch

    @Test func theTorchIsOffWheneverThePageAppears() async throws {
        let source = FixedFrameSource()
        let model = model(source: source)
        await model.appeared()
        #expect(!model.torchOn)
        model.setTorch(true)
        #expect(model.torchOn)
        #expect(source.torchOn)
        // It stays as set through a photo.
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        #expect(source.torchOn)

        model.closed()
        await model.appeared()
        #expect(!model.torchOn)
        #expect(!source.torchOn)
    }

    // MARK: access and load checks

    @Test func deniedAccessStartsNoCamera() async throws {
        let source = FixedFrameSource()
        let model = model(source: source, camera: .fixed(false))
        await model.appeared()
        #expect(model.flow.state == .denied)
        #expect(!source.isRunning)
        #expect(!model.shutterEnabled)
    }

    @Test func aBuildWhoseModelsFailTheirLoadChecksShowsTheErrorPairWithTheShutterDisabled() async throws {
        let model = model(models: nil)
        #expect(model.unavailable == .error(kind: "no models"))
        #expect(lines.all == ["event=capture.unavailable code=no models"])
        await model.appeared()
        try await wait(for: "tracking") { model.tracking == .established }
        #expect(!model.shutterEnabled)

        struct NoSegmenter: ModelProvider {
            struct Failed: Error {}
            func segmenter() throws -> any SegmenterModel { throw Failed() }
            func depthCompletion() throws -> (any DepthCompletionModel)? { StubDepthCompletion() }
            func reconstruction() throws -> (any ReconstructionModel)? { nil }
        }
        #expect(self.model(models: NoSegmenter()).unavailable == .error(kind: "segmenter"))
        #expect(self.model(models: Failing(role: .depthCompletion)).unavailable == .error(kind: "depth completion"))
        #expect(self.model(models: Failing(role: .reconstruction)).unavailable == .error(kind: "reconstruction"))
    }

    /// A segmenter whose file passes its load checks and throws at its predictions, as one with
    /// damaged weights does, for as long as `damaged` holds.
    private final class DamagedSegmenter: SegmenterModel, ModelProvider {
        let identity = ModelIdentity(source: .bundled, version: "1")
        let foodListVersion = FoodList.version
        let inputSide = 641
        private let damaged = Mutex(true)

        func mend() { damaged.withLock { $0 = false } }

        func scores(for input: LetterboxedImage) async throws -> ClassScores {
            if damaged.withLock({ $0 }) { throw CocoaError(.fileReadCorruptFile) }
            return try await StubSegmenter().scores(for: input)
        }

        func segmenter() -> any SegmenterModel { self }
        func depthCompletion() -> (any DepthCompletionModel)? { nil }
        func reconstruction() -> (any ReconstructionModel)? { nil }
    }

    @Test func aSegmenterThatThrowsOnTheLiveViewShowsTheErrorPairUntilARunSucceeds() async throws {
        let segmenter = DamagedSegmenter()
        let model = model(models: segmenter)
        #expect(model.unavailable == nil)
        await model.appeared()
        try await wait(for: "the error pair") { model.unavailable == .error(kind: "segmenter") }
        #expect(!model.shutterEnabled)
        // Several runs have failed by now, and the failure is logged once.
        try await Task.sleep(for: .seconds(1))
        #expect(model.unavailable == .error(kind: "segmenter"))
        #expect(lines.all == ["event=capture.unavailable code=segmenter"])

        segmenter.mend()
        try await wait(for: "the shutter") { model.shutterEnabled }
        #expect(model.unavailable == nil)
    }

    @Test func aBuildWithTheSegmenterAloneIsReadyAndMakesAnEstimateByDepth() async throws {
        let model = model(models: StubModels(hasReconstruction: false, hasDepthCompletion: false))
        #expect(model.unavailable == nil)
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the review") { isReview(model) }
        guard case .review(let draft) = model.flow.state else { return }
        #expect(draft.estimate.chosenMethod == .depth)
        #expect(draft.estimate.models.map(\.role) == [.segmenter])
    }

    /// The stub models, but for one that fails its load checks.
    private struct Failing: ModelProvider {
        let role: ModelRole

        func segmenter() throws -> any SegmenterModel {
            if role == .segmenter { throw ModelRefusal(role: role, reason: .noVersion) }
            return StubSegmenter()
        }

        func depthCompletion() throws -> (any DepthCompletionModel)? {
            if role == .depthCompletion { throw ModelRefusal(role: role, reason: .noVersion) }
            return StubDepthCompletion()
        }

        func reconstruction() throws -> (any ReconstructionModel)? {
            if role == .reconstruction { throw ModelRefusal(role: role, reason: .noThreshold) }
            return StubReconstruction()
        }
    }

    @Test func theLicenceRecordsTheModelsCarryAreWhatAboutShows() {
        let record = { (name: String) in
            LicenceRecord(sources: [.init(name: name, kind: "weights", version: "1", licence: "Apache-2.0", attribution: "\(name), Apache 2.0")], strictest: ["Apache-2.0"])
        }
        struct Segmenter: SegmenterModel {
            let identity = ModelIdentity(source: .bundled, version: "1")
            let foodListVersion = FoodList.version
            let inputSide = 641
            let licence: LicenceRecord?
            func scores(for input: LetterboxedImage) async throws -> ClassScores { try await StubSegmenter().scores(for: input) }
        }
        struct Completion: DepthCompletionModel {
            let identity = ModelIdentity(source: .bundled, version: "1")
            let licence: LicenceRecord?
            func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
                try await StubDepthCompletion().complete(photo: photo, lens: lens, depth: depth)
            }
        }
        struct Licensed: ModelProvider {
            let segmenterLicence: LicenceRecord
            let completionLicence: LicenceRecord
            func segmenter() -> any SegmenterModel { Segmenter(licence: segmenterLicence) }
            func depthCompletion() -> (any DepthCompletionModel)? { Completion(licence: completionLicence) }
            // The stub reconstruction carries none.
            func reconstruction() -> (any ReconstructionModel)? { StubReconstruction() }
        }
        let services = model(models: Licensed(segmenterLicence: record("Segmenter"), completionLicence: record("Completion"))).services
        #expect(services.modelLicences == [record("Segmenter"), record("Completion")])
        #expect(model().services.modelLicences.isEmpty)
    }

    // MARK: a capture and its log trail

    @Test func aTapThatFiresIsLoggedWithEachStageAndOpensTheReview() async throws {
        let model = model()
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        // Estimating shows in the tap's own turn (14.1), and a second tap takes no second photo.
        #expect(model.flow.state == .estimating(input: nil, phase: .device(.findingFood)))
        #expect(model.holdsWork)
        model.shutterTapped()
        try await wait(for: "the review") { isReview(model) }
        #expect(model.holdsWork)

        guard case .review(let draft) = model.flow.state else { return }
        let attempt = draft.input.attempt.uuidString
        #expect(lines.all.filter { $0.hasPrefix("event=shutter") } == ["event=shutter.fired id=\(attempt) code=topDown"])
        let stages = ["segment.top", "foods", "volume.prepare", "volume.measure", "nutrients", "confidence"]
        #expect(lines.all.filter { $0.hasPrefix("event=stage.start") } == stages.map { "event=stage.start id=\(attempt) code=\($0)" })
        #expect(lines.all.filter { $0.hasPrefix("event=stage.end") }.count == stages.count)
        // The photo is the frame, encoded once as HEIC, and the settings are those read at the tap.
        #expect(try PhotoDecoder.decode(draft.input.top.photo).size == FixedFrameSource.size)
        #expect(draft.input.settings == CaptureSettings(path: .oneView, hasDepthSensor: true, obliqueTiltUnlocked: false))
        #expect(draft.estimate.stub)
        #expect(draft.estimate.chosenMethod == .depth)
        #expect(draft.estimate.foods.map(\.name) == ["White rice"])
    }

    /// `Record` writes it with the meal (training 12.1, 12.2).
    @Test(arguments: [true, false])
    func anAttemptMadeWithDeveloperModeOnLeavesItsEstimationLogEntry(developerMode: Bool) async throws {
        DeveloperMode(defaults: defaults).isOn = developerMode
        let model = model()
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the review") { isReview(model) }

        guard case .review(let draft) = model.flow.state else { return }
        #expect(model.logEntry?.attempt == (developerMode ? draft.input.attempt : nil))
        #expect(model.logEntry?.carbohydrate == (developerMode ? draft.estimate.totals.carbohydrate : nil))
        #expect(shown(model) == (developerMode ? ["event=result.shown id=\(draft.input.attempt.uuidString)"] : []))
    }

    /// The lines written as the page shows the model's result (training 11.5).
    private func shown(_ model: CaptureModel) -> [String] {
        let lines = Lines()
        model.resultShown(log: Log(category: "training") { _, line in lines.add(line) })
        return lines.all
    }

    @Test func aRefusalShownIsLoggedByItsAttemptAndOneMadeBeforeTheEstimatorRanIsNot() async throws {
        DeveloperMode(defaults: defaults).isOn = true
        let model = model(volume: DebugCapture.Volume(refusal: .noSurface))
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the refusal") { refusal(model) == .reason(.noSurface) }
        let attempt = try #require(model.logEntry?.attempt)
        #expect(shown(model) == ["event=result.shown id=\(attempt.uuidString)"])

        model.retry()
        try await wait(for: "the shutter again") { model.shutterEnabled }
        model.shutterTapped()
        model.send(.photoFailed(kind: "no frame"))
        #expect(refusal(model) == .error(kind: "no frame"))
        #expect(shown(model) == [])
    }

    @Test func aBlockedTapIsLoggedWithItsConditionAndShowsItsChip() async throws {
        let model = model(source: FixedFrameSource(distance: 200))
        await model.appeared()
        try await wait(for: "tracking") { model.tracking == .established && model.distance != nil }
        #expect(!model.shutterEnabled)
        model.shutterTapped()
        #expect(model.flow.state == live)
        #expect(model.chip == .tooClose)
        #expect(model.status == .blocked(.tooClose))
        #expect(lines.all == ["event=shutter.blocked code=tooClose"])
        // The chip goes after its 1.5 seconds.
        try await Task.sleep(for: .seconds(1))
        #expect(model.chip == .tooClose)
        try await wait(for: "the chip to go") { model.chip == nil }
    }

    @Test func aRefusalAndAFailureAreLoggedWithTheirReasonAndKind() async throws {
        let refused = model(volume: DebugCapture.Volume(refusal: .noSurface))
        await refused.appeared()
        try await wait(for: "the shutter") { refused.shutterEnabled }
        refused.shutterTapped()
        try await wait(for: "the refusal") { refusal(refused) != nil }
        #expect(refusal(refused) == .reason(.noSurface))
        #expect(!refused.holdsWork)
        #expect(refused.frozen.map(\.id) == [.topDown])
        #expect(lines.all.contains { $0.hasPrefix("event=estimate.refused") && $0.hasSuffix("code=noSurface") })

        let named = model(volume: DebugCapture.Volume(failure: .named))
        await named.appeared()
        try await wait(for: "the shutter") { named.shutterEnabled }
        named.shutterTapped()
        try await wait(for: "the failure") { refusal(named) != nil }
        #expect(refusal(named) == .error(kind: "out of memory"))
        #expect(lines.all.contains { $0.hasPrefix("event=estimate.failed") && $0.hasSuffix("code=out of memory") })

        let unnamed = model(volume: DebugCapture.Volume(failure: .unnamed))
        await unnamed.appeared()
        try await wait(for: "the shutter") { unnamed.shutterEnabled }
        unnamed.shutterTapped()
        try await wait(for: "the failure") { refusal(unnamed) != nil }
        #expect(refusal(unnamed) == .error(kind: nil))
        #expect(lines.all.contains { $0.hasPrefix("event=estimate.failed") && $0.hasSuffix("code=none") })
    }

    @Test func retryAndCancelReturnToTheLiveCameraAndTwoViewSetsTheStoredPath() async throws {
        let model = model(volume: DebugCapture.Volume(refusal: .noScale))
        await model.appeared()
        for action in [model.retry, { model.send(.cancel) }, { model.send(.useTwoView) }] {
            try await wait(for: "the shutter") { model.shutterEnabled }
            model.shutterTapped()
            try await wait(for: "the refusal") { refusal(model) != nil }
            action()
            #expect(model.flow.state == live)
            #expect(model.frozen.isEmpty)
        }
        #expect(model.path == .twoView)
        #expect(defaults.string(forKey: CaptureDefaults.path) == "twoView")
    }

    @Test func closingDuringAnEstimateLeavesTheLiveCameraAtTheNextOpening() async throws {
        let model = model(volume: DebugCapture.Volume(slow: true))
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the photo") { if case .estimating(.some, _) = model.flow.state { true } else { false } }
        model.closed()
        #expect(model.flow.state == live)
        await model.appeared()
        // The abandoned estimate's result changes nothing when it arrives.
        try await Task.sleep(for: .seconds(4))
        #expect(model.flow.state == live)
    }

    // MARK: the observers

    /// Adds a line for each call to those the model logs, the first only as it returns.
    private struct Told: AttemptObserver {
        struct Refused: Error {}

        let lines: Lines
        var fails = false

        private func add(_ line: String) throws {
            lines.add("told \(line)")
            if fails { throw Refused() }
        }

        func attemptStarted(_ input: CaptureInput, context: AttemptContext) async throws {
            try? await Task.sleep(for: .milliseconds(300))
            try add("input \(input.attempt) \(context.foodListVersion)")
        }

        func started(_ stage: String, attempt: UUID) throws { try add("stage \(stage)") }
        func attemptCancelled(attempt: UUID) throws { try add("cancelled \(attempt)") }
        func attemptFinished(_ record: AttemptRecord) throws { try add("finished \(record.input.attempt)") }
        func mealRecorded(attempt: UUID) throws {}
    }

    /// Training 11.8 and 11.10: the input before the model host and any model, and each stage before it runs.
    @Test func theObserversHaveTheInputBeforeAnythingRunsAndEachStageBeforeItDoes() async throws {
        DeveloperMode(defaults: defaults).isOn = true
        defaults.set(true, forKey: CaptureDefaults.modelHostOn)
        // Not on the local network, so it is refused as soon as it is asked for.
        defaults.set("203.0.113.9:8791", forKey: CaptureDefaults.modelHostAddress)
        let model = model(observers: [Told(lines: lines)])
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the review") { isReview(model) }
        guard case .review(let draft) = model.flow.state else { return }

        let all = lines.all
        let input = try #require(all.firstIndex(of: "told input \(draft.input.attempt) \(FoodList.version)"))
        let host = try #require(all.firstIndex { $0.hasPrefix("event=host.refused") })
        let stages = all.indices.filter { all[$0].hasPrefix("event=stage.start") }
        #expect(input < host && host < (stages.first ?? 0))
        for start in stages {
            #expect(all[start - 1] == "told stage \(all[start].split(separator: "=").last ?? "")")
        }
        #expect(stages.count == 6)
        #expect(all.filter { $0.hasPrefix("told finished") || $0.hasPrefix("told cancelled") } == ["told finished \(draft.input.attempt)"])
    }

    @Test func aSurfaceClosedDuringTheEstimateCancelsTheAttemptAndDoesNotFinishIt() async throws {
        let model = model(volume: DebugCapture.Volume(slow: true), observers: [Told(lines: lines)])
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the volume step") { lines.all.contains("told stage volume.prepare") }
        model.closed()
        try await wait(for: "the cancellation") { lines.all.contains { $0.hasPrefix("told cancelled") } }
        #expect(!lines.all.contains { $0.hasPrefix("told finished") })
    }

    @Test func anObserverThatThrowsChangesNothing() async throws {
        let model = model(observers: [Told(lines: lines, fails: true)])
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the review") { isReview(model) }
        // The input, the six stages and the end.
        #expect(lines.all.filter { $0.hasPrefix("event=observer.failed") }.count == 8)
    }

    // MARK: waiting for a model

    @Test func aModelIsWaitedForAsLongAsIsSetOnlyWithDeveloperModeOn() {
        let developerMode = DeveloperMode(defaults: defaults)
        #expect(CaptureServices.modelLimit(developerMode, defaults) == .seconds(30))
        developerMode.isOn = true
        #expect(CaptureServices.modelLimit(developerMode, defaults) == .seconds(30))
        defaults.set(300, forKey: CaptureDefaults.modelWait)
        #expect(CaptureServices.modelLimit(developerMode, defaults) == .seconds(300))
        developerMode.isOn = false
        #expect(CaptureServices.modelLimit(developerMode, defaults) == .seconds(30))
    }

    /// The stub models, with a reconstruction that returns once `hold` is finished, whether or not it is still waited for.
    private struct HeldModels: ModelProvider, ReconstructionModel {
        let identity = ModelIdentity(source: .stub, version: "held")
        let scaleThreshold = 0.0
        let licence: LicenceRecord? = nil
        let held: AsyncStream<Void>
        let hold: AsyncStream<Void>.Continuation

        init() { (held, hold) = AsyncStream.makeStream() }

        func segmenter() -> any SegmenterModel { StubSegmenter() }
        func depthCompletion() -> (any DepthCompletionModel)? { StubDepthCompletion() }
        func reconstruction() -> (any ReconstructionModel)? { self }

        func reconstruct(photo: Data, lens: LensParameters) async throws -> Estimation.Reconstruction {
            await Task { [held] in for await _ in held {} }.value
            return try await StubReconstruction().reconstruct(photo: photo, lens: lens)
        }
    }

    /// The second capture's estimator is made for a model host, which gives nothing.
    @Test(arguments: [false, true])
    func aLateShapeModelHoldsBackThoseOfTheNextCaptureUntilItReturns(replacesVolumeStep: Bool) async throws {
        DeveloperMode(defaults: defaults).isOn = true
        defaults.set(3, forKey: CaptureDefaults.modelWait)
        defaults.set("203.0.113.9:8791", forKey: CaptureDefaults.modelHostAddress)
        let models = HeldModels()
        let model = model(models: models, volume: replacesVolumeStep ? DebugCapture.Volume() : nil)
        await model.appeared()
        /// What became of the reconstruction and the depth completion in one capture.
        func capture() async throws -> [String] {
            let before = lines.all.count
            try await wait(for: "the shutter") { model.shutterEnabled }
            model.shutterTapped()
            try await wait(for: "the review") { isReview(model) }
            model.send(.retake)
            return lines.all.dropFirst(before).filter { $0.hasPrefix("event=model.end") }.compactMap { $0.split(separator: "=").last.map(String.init) }
        }
        #expect(try await capture() == ["timeout", "busy"])

        defaults.set(true, forKey: CaptureDefaults.modelHostOn)
        #expect(try await capture() == ["busy", "busy"])
        #expect(lines.all.contains { $0.hasPrefix("event=host.refused") })

        defaults.set(false, forKey: CaptureDefaults.modelHostOn)
        defaults.set(30, forKey: CaptureDefaults.modelWait)
        models.hold.finish()
        #expect(try await capture() == ["answered", "answered"])
    }

    // MARK: the screen

    @Test func theScreenIsKeptOnOnlyWhileAnEstimateRuns() async throws {
        for step in [nil, DebugCapture.Volume(refusal: .noSurface), DebugCapture.Volume(failure: .named)] {
            let model = model(volume: step)
            await model.appeared()
            try await wait(for: "the shutter") { model.shutterEnabled }
            #expect(!model.keepsScreenOn)
            model.shutterTapped()
            #expect(model.keepsScreenOn)
            try await wait(for: "the result") { isReview(model) || refusal(model) != nil }
            #expect(!model.keepsScreenOn)
        }

        let closed = model(volume: DebugCapture.Volume(slow: true))
        await closed.appeared()
        try await wait(for: "the shutter") { closed.shutterEnabled }
        closed.shutterTapped()
        #expect(closed.keepsScreenOn)
        closed.closed()
        #expect(!closed.keepsScreenOn)
    }

    // MARK: the path

    @Test func thePathIs1ViewAtFirstUseAndIsKeptWhenChosen() async throws {
        let first = model()
        #expect(first.path == .oneView)
        await first.appeared()
        first.choose(.twoView)
        #expect(defaults.string(forKey: CaptureDefaults.path) == "twoView")
        #expect(model().path == .twoView)

        // A path set elsewhere while the page is closed shows at its next opening.
        first.closed()
        defaults.set("oneView", forKey: CaptureDefaults.path)
        await first.appeared()
        #expect(first.path == .oneView)
        #expect(defaults.string(forKey: CaptureDefaults.path) == "oneView")
    }

    // MARK: copy

    @Test func theTorchIsAFlashlightSymbolThatSaysWhetherItIsOnAndIsLabelledTorch() {
        #expect(CaptureCopy.torchSymbol(on: false) == "flashlight.off.fill")
        #expect(CaptureCopy.torchSymbol(on: true) == "flashlight.on.fill")
        #expect(CaptureCopy.torch == "Torch")
    }

    @Test func theTelemetryLineShowsTiltToOneDecimalAndDistanceInWholeCentimetres() {
        #expect(CaptureCopy.telemetry(tilt: 1.84, distance: 338) == "tilt 1.8° · dist 34 cm")
        #expect(CaptureCopy.telemetry(tilt: 0, distance: 350) == "tilt 0.0° · dist 35 cm")
        #expect(CaptureCopy.telemetry(tilt: 25.05, distance: nil) == "tilt 25.1° · dist – cm")
        #expect(CaptureCopy.awaiting(.topDown, path: .oneView) == "1-VIEW")
        #expect(CaptureCopy.awaiting(.topDown, path: .twoView) == "2-VIEW · NADIR")
        #expect(CaptureCopy.awaiting(.oblique, path: .twoView) == "2-VIEW · OBLIQUE")
    }

    @Test func theLevelsBubbleMovesTowardTheRaisedEdgeAndReachesTheRingAt15Degrees() {
        func expect(_ across: Double, _ along: Double, at x: CGFloat, _ y: CGFloat) {
            let offset = LevelView.offset(Tilt.Deviation(across: across, along: along))
            #expect(abs(offset.width - x) < 1e-9 && abs(offset.height - y) < 1e-9, "\(offset)")
        }
        #expect(LevelView.offset(Tilt.Deviation(across: 0, along: 0)) == .zero)
        // The screen's top edge raised 10°: up, two thirds of the way. Its right edge: to the right.
        expect(0, 10, at: 0, -16)
        expect(-10, 0, at: 16, 0)
        // Held at the ring beyond 15°, in the direction of the tilt.
        expect(0, 30, at: 0, -24)
        expect(-9, 12, at: 14.4, -19.2)
        expect(-18, 24, at: 14.4, -19.2)
    }

    @Test func eachRefusalHasTheChipAndHintOfCaptureErrorMd() {
        let expected: [(RefusalReason, String, String)] = [
            (.tooTilted, "too tilted", "Target 25°"), (.trackingLost, "tracking lost", "Retake second photo"),
            (.noFood, "no food", "Show the meal clearly"), (.noSurface, "no surface", "Use a flat surface"),
            (.unevenSurface, "uneven surface", "Use a flat surface"), (.noScale, "no scale", "Use two-view mode"),
            (.noCard, "no card", "Lay a card by the plate"), (.noVolume, "no volume", "Retake the photo"),
        ]
        #expect(expected.map(\.0) == RefusalReason.allCases)
        for (reason, chip, hint) in expected {
            #expect(RefusalCopy.chip(.reason(reason)) == chip)
            #expect(RefusalCopy.hint(.reason(reason)) == hint)
        }
        #expect(RefusalCopy.chip(.error(kind: "out of memory")) == "error")
        #expect(RefusalCopy.hint(.error(kind: "out of memory")) == "out of memory")
        #expect(RefusalCopy.hint(.error(kind: nil)) == "no reason given")
        // A kind is shown in at most three words.
        #expect(RefusalCopy.hint(.error(kind: "depth_completion.timeout")) == "depth completion timeout")
        #expect(RefusalCopy.hint(.error(kind: "a.b.c.d")) == "a b c")
    }

    // MARK: Settings read at the shutter tap (13.9, 13.11, 13.12)

    @Test func theEstimateOrderIsReadAtEachTapSoAChangeAppliesFromTheNextCapture() {
        let model = model()
        #expect(model.settingsNow().estimateOrder == nil)

        defaults.set(EstimateOrderSetting.moved(EstimateOrder.defaultMethods, from: [5], to: 0), forKey: CaptureDefaults.estimateOrder)
        #expect(model.settingsNow().estimateOrder == [.own, .depth, .fused, .scaled, .card, .stereo])

        defaults.removeObject(forKey: CaptureDefaults.estimateOrder)
        #expect(model.settingsNow().estimateOrder == nil)
    }

    @Test func theStoredOrderHoldsMethodNamesOnly() {
        let build = EstimateOrder(version: "t", paths: [.oneView: PathOrder(entries: [
            .method(.fused), .blend(MethodName("depth+fused"), weights: [.depth: 0.5, .fused: 0.5]), .remote("m", way: .named), .method(.depth),
        ])])
        // With none stored: the build's methods for the path, then the methods it lacks; no blend, no remote entry.
        let shown = EstimateOrderSetting.inEffect(stored: nil, build: build, path: .oneView)
        #expect(shown == [.fused, .depth, .scaled, .card, .stereo, .own])
        #expect(EstimateOrderSetting.inEffect(stored: nil, build: build, path: .twoView) == EstimateOrder.defaultMethods)

        let stored = EstimateOrderSetting.moved(shown, from: [5], to: 0)
        #expect(stored == ["own", "fused", "depth", "scaled", "card", "stereo"])
        #expect(EstimateOrderSetting.inEffect(stored: stored, build: build, path: .twoView) == [.own, .fused, .depth, .scaled, .card, .stereo])
        // A stored order that lacks a method shows it after its own.
        #expect(EstimateOrderSetting.inEffect(stored: ["own"], build: .default, path: .oneView) == [.own, .depth, .fused, .scaled, .card, .stereo])
    }

    @Test func aMethodAddedToTheTableIsListedAfterTheOthers() {
        let table = StandardVolume.table.map(\.name)
        #expect(EstimateOrderSetting.inEffect(stored: nil, build: .default, path: .oneView) == table)
        let raised = MethodName("raised")
        #expect(EstimateOrderSetting.inEffect(stored: nil, build: .default, path: .oneView, methods: table + [raised]) == table + [raised])
        #expect(EstimateOrderSetting.inEffect(stored: ["own"], build: .default, path: .oneView, methods: table + [raised]).last == raised)
    }

    @Test func theObliqueTiltUnlockHasNoEffectWhileDeveloperModeIsOff() {
        let developerMode = DeveloperMode(defaults: defaults)
        let model = model()
        defaults.set(true, forKey: CaptureDefaults.obliqueTiltUnlocked)
        developerMode.isOn = false
        #expect(!model.settingsNow().obliqueTiltUnlocked)
        developerMode.isOn = true
        #expect(self.model().settingsNow().obliqueTiltUnlocked)
    }
}
