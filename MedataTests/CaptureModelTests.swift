import Estimation
import Foundation
@testable import Medata
import Platform
import Synchronization
import Testing

/// The capture page's model with the fixed frame source and the stub models: when the camera runs
/// (1.2, 1.8, 2.7) and what the log holds for each tap and outcome (2.8, 7.2). The transitions
/// themselves are `CaptureFlowTests`' in the package.
@MainActor
final class CaptureModelTests {
    private let suite = "CaptureModelTests-\(UUID())"
    private let defaults: UserDefaults
    private let lines = Lines()

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    // MARK: The camera's life (1.2, 1.8)

    @Test func everyStartRaisesTheSessionGeneration() async {
        let (model, source) = make()
        await model.appeared()
        #expect(source.isRunning)
        #expect(model.flow.sessionGeneration == 1)
        model.sceneChanged(to: .inactive)
        model.sceneChanged(to: .active)
        #expect(model.flow.sessionGeneration == 2)
        model.disappeared()
        await model.appeared()
        #expect(model.flow.sessionGeneration == 3)
        #expect(source.generation == 3)
    }

    @Test func leavingTheForegroundPausesInTheSameTurnAndDropsTheHeldTopDown() async throws {
        defaults.set(CapturePath.twoView.rawValue, forKey: CaptureModel.pathKey)
        let (model, source) = make()
        await model.appeared()
        model.shutterTapped()
        try await until { Self.holdsTop(model) }

        model.sceneChanged(to: .background)
        #expect(!source.isRunning)
        #expect(model.readings == nil)
        #expect(model.flow.state == .live(awaiting: .topDown, held: nil))
    }

    @Test func aHeldTopDownIsDroppedWhenTheCameraRunsAgain() async throws {
        defaults.set(CapturePath.twoView.rawValue, forKey: CaptureModel.pathKey)
        let (model, source) = make()
        await model.appeared()
        model.shutterTapped()
        try await until { Self.holdsTop(model) }

        model.sceneChanged(to: .inactive)
        #expect(!source.isRunning)
        model.sceneChanged(to: .active)
        #expect(source.isRunning)
        #expect(model.flow.state == .live(awaiting: .topDown, held: nil))
    }

    @Test func returningGivesFramesAgain() async throws {
        let (model, source) = make()
        await model.appeared()
        model.sceneChanged(to: .background)
        #expect(await (try? source.takePhoto(.topDown, findsCard: false, top: nil)) == nil)

        model.sceneChanged(to: .active)
        #expect(model.readings != nil)
        let frame = try await source.takePhoto(.topDown, findsCard: false, top: nil).frame
        #expect(frame.sessionGeneration == 2)
    }

    @Test func theTorchIsOffWheneverThePageAppears() async {
        let (model, source) = make()
        await model.appeared()
        model.setTorch(true)
        #expect(source.torchOn)
        model.disappeared()
        await model.appeared()
        #expect(!model.torchOn)
        #expect(!source.torchOn)
    }

    @Test func thePathIsKeptAndIsOneViewAtFirst() async {
        let (model, _) = make()
        #expect(model.flow.path == .oneView)
        await model.appeared()
        model.choosePath(.twoView)
        #expect(defaults.string(forKey: CaptureModel.pathKey) == "twoView")
        #expect(make().model.flow.path == .twoView)
    }

    // MARK: 2-view and the card (2.1, 2.4, 4.16)

    /// The detector runs live only where the gate asks for a card: 2-view, no depth sensor, the
    /// top-down awaited (design, The card).
    @Test func theCardIsLookedForLiveOnlyInTwoViewWithNoDepthSensorWhileTheTopDownIsAwaited() async throws {
        let (model, source) = make(FixedFrameSource.Options(hasDepthSensor: false, hasCard: true))
        await model.appeared()
        #expect(!source.detectsCards, "1-view")

        model.choosePath(.twoView)
        #expect(source.detectsCards)
        try await until { model.readings?.cardSeenAt != nil && model.shutterReady }
        model.shutterTapped()
        try await until { Self.holdsTop(model) }
        #expect(!source.detectsCards, "the oblique is awaited")

        let (withDepth, depthSource) = make(FixedFrameSource.Options(hasCard: true))
        await withDepth.appeared()
        withDepth.choosePath(.twoView)
        #expect(!depthSource.detectsCards, "a phone with a depth sensor")
    }

    @Test func withNoDepthSensorTwoViewWaitsForACard() async throws {
        let (model, _) = make(FixedFrameSource.Options(hasDepthSensor: false))
        await model.appeared()
        try await until { model.shutterReady }
        model.choosePath(.twoView)
        #expect(!model.shutterReady)
        model.shutterTapped()
        #expect(model.chip == .noCard)
    }

    /// The top-down's card goes into the capture, and both stored photos are blanked over it.
    @Test func theTopDownsCardGoesIntoTheCaptureAndBothPhotosAreBlanked() async throws {
        defaults.set(CapturePath.twoView.rawValue, forKey: CaptureModel.pathKey)
        let (model, _) = make(FixedFrameSource.Options(hasCard: true))
        await model.appeared()
        try await until { model.shutterReady }
        model.shutterTapped()
        try await until { Self.holdsTop(model) }
        let draft = try await review(model)

        #expect(draft.input.card == FixedFrameSource.card)
        let centre = PixelPoint(x: 77, y: 54)
        #expect(try Self.pixel(at: centre, of: draft.input.top.photo) == [128, 128, 128])
        let oblique = try #require(draft.input.oblique)
        let top = HeldTop(attempt: draft.input.attempt, frame: draft.input.top, pairBroken: false, card: FixedFrameSource.card)
        let projected = try #require(CardBlanking.areas(found: nil, lens: oblique.lens, pose: oblique.pose, top: top).first)
        let middle = PixelPoint(x: projected.map(\.x).reduce(0, +) / 4, y: projected.map(\.y).reduce(0, +) / 4)
        #expect(try Self.pixel(at: middle, of: oblique.photo) == [128, 128, 128], "the top-down card projected into the oblique")
        #expect(try Self.pixel(at: centre, of: oblique.photo) == [128, 128, 128], "the card found in the oblique")
    }

    @Test func oneViewUsesNoCard() async throws {
        let (model, _) = make(FixedFrameSource.Options(hasCard: true))
        await model.appeared()
        let draft = try await review(model)
        #expect(draft.input.card == nil)
        #expect(try Self.pixel(at: PixelPoint(x: 77, y: 54), of: draft.input.top.photo) != [128, 128, 128], "not blanked")
    }

    /// The torch stays as set through both photos of a 2-view capture (1.2).
    @Test func theTorchStaysAsSetThroughBothPhotos() async throws {
        defaults.set(CapturePath.twoView.rawValue, forKey: CaptureModel.pathKey)
        let (model, source) = make()
        await model.appeared()
        model.setTorch(true)
        try await until { model.shutterReady }
        model.shutterTapped()
        try await until { Self.holdsTop(model) }
        #expect(model.torchOn && source.torchOn)
        _ = try await review(model)
        #expect(model.torchOn && source.torchOn)
    }

    // MARK: Estimating (2.5, 2.6, 2.7)

    @Test func aTapOnTheFixedFrameGivesTheReview() async throws {
        let (model, _) = make()
        await model.appeared()
        model.shutterTapped()
        guard case .estimating = model.flow.state else {
            Issue.record("not estimating: \(model.flow.state)")
            return
        }
        #expect(model.flow.holdsWork)
        try await until { if case .review = model.flow.state { true } else { false } }
    }

    /// The order Settings › Capture stores is method names only, read at each shutter tap, so a change
    /// applies from the next capture (4.19, 13.12).
    @Test func theUsersOrderIsReadAtTheShutterTapSoAChangeAppliesFromTheNextCapture() async throws {
        let (model, _) = make()
        await model.appeared()
        let first = try await review(model)
        #expect(first.input.settings.userOrder == nil && first.estimate.order?.setByUser == false)
        #expect(first.estimate.chosen == .depth)

        defaults.set(["own", "depth"], forKey: CaptureModel.orderKey)
        model.send(.retake)
        let second = try await review(model)
        #expect(second.input.settings.userOrder == [.own, .depth])
        #expect(second.estimate.order?.setByUser == true)
        #expect(second.estimate.order.map { Array($0.entries.prefix(2)) } == [.method(.own), .method(.depth)])
        #expect(second.estimate.chosen == .own)

        defaults.removeObject(forKey: CaptureModel.orderKey)
        model.send(.retake)
        #expect(try await review(model).estimate.chosen == .depth)
    }

    /// `Oblique tilt unlocked` reaches the gate and the capture only while developer mode is on (13.9).
    @Test func obliqueTiltUnlockedCountsOnlyWhileDeveloperModeIsOn() async throws {
        defaults.set(true, forKey: CaptureModel.obliqueTiltKey)
        let (model, _) = make()
        await model.appeared()
        #expect(try await review(model).input.settings.obliqueTiltUnlocked == false)

        DeveloperMode(defaults: defaults).isOn = true
        model.send(.retake)
        #expect(try await review(model).input.settings.obliqueTiltUnlocked == true)
    }

    @Test func closingDuringAnEstimateLeavesTheLiveCamera() async throws {
        let (model, _) = make()
        await model.appeared()
        model.shutterTapped()
        model.disappeared()
        #expect(model.flow.state == .live(awaiting: .topDown, held: nil))
        try await Task.sleep(for: .seconds(1))
        #expect(model.flow.state == .live(awaiting: .topDown, held: nil))
    }

    // MARK: The log (2.8, 7.2)

    @Test func everyTapLogsThatItFiredOrWhatBlockedIt() async throws {
        let (blocked, _) = make(FixedFrameSource.Options(distance: 200))
        await blocked.appeared()
        blocked.shutterTapped()
        blocked.shutterTapped()
        #expect(blocked.chip == .tooClose)
        #expect(blocked.warnings == 2)
        #expect(lines.events("shutter.blocked") == ["event=shutter.blocked code=tooClose", "event=shutter.blocked code=tooClose"])

        defaults.set(CapturePath.twoView.rawValue, forKey: CaptureModel.pathKey)
        let (ready, _) = make()
        await ready.appeared()
        ready.shutterTapped()
        // A second tap while the photo is taken is blocked as busy, and takes no photo (2.3).
        ready.shutterTapped()
        let fired = lines.events("shutter.fired")
        #expect(fired.count == 1)
        #expect(fired.first?.hasSuffix("code=topDown") == true)
        #expect(lines.events("shutter.blocked").last == "event=shutter.blocked code=busy")
    }

    @Test func aRefusalIsLoggedWithItsReason() async throws {
        let (model, _) = make(FixedFrameSource.Options(hasDepthSensor: false), models: StubModels(withReconstruction: false))
        await model.appeared()
        model.shutterTapped()
        try await until { if case .refused = model.flow.state { true } else { false } }
        guard case .refused(.reason(let reason), _, _) = model.flow.state else {
            Issue.record("not a refusal: \(model.flow.state)")
            return
        }
        #expect(lines.events("estimate.refused").contains { $0.hasSuffix("code=\(reason.rawValue)") })
    }

    @Test func aRefusalAtCaptureIsLoggedWithItsReason() async throws {
        defaults.set(CapturePath.twoView.rawValue, forKey: CaptureModel.pathKey)
        let (model, source) = make()
        await model.appeared()
        model.shutterTapped()
        try await until { Self.holdsTop(model) }
        source.loseTracking()
        try await until { model.readings?.tracking == .normal }

        model.shutterTapped()
        try await until { if case .refused = model.flow.state { true } else { false } }
        guard case .refused(.reason(.trackingLost), _, _) = model.flow.state else {
            Issue.record("not refused for lost tracking: \(model.flow.state)")
            return
        }
        #expect(lines.events("estimate.refused").contains { $0.hasSuffix("code=trackingLost") })
    }

    @Test func aFailureIsLoggedWithItsKind() async throws {
        let (model, _) = make(models: FailingModels())
        await model.appeared()
        model.shutterTapped()
        try await until { if case .refused = model.flow.state { true } else { false } }
        guard case .refused(.error(kind: "out of memory"), _, _) = model.flow.state else {
            Issue.record("not the failure: \(model.flow.state)")
            return
        }
        #expect(lines.events("estimate.failed").contains { $0.hasSuffix("code=out_of_memory") })
    }

    /// The page then shows the `error` pair and disables the shutter (7.2, design, Error Handling).
    @Test(arguments: [
        (ModelLoadError(role: .segmenter, reason: .missing), "no segmenter"),
        (ModelLoadError(role: .depthCompletion, reason: .version), "depth completion invalid"),
        (ModelLoadError(role: .reconstruction, reason: .threshold), "reconstruction invalid"),
    ])
    func aModelThatFailsItsLoadChecksLeavesNoEstimatorAndSaysWhy(error: ModelLoadError, failure: String) {
        let services = CaptureServices.load(models: .failure(error), developerMode: DeveloperMode(defaults: defaults))
        #expect(services.estimator == nil && services.failure == failure)
        #expect(!services.foodDatabaseLicences.isEmpty && services.modelLicences.isEmpty)
        let model = CaptureModel(services: services, source: FixedFrameSource(options: FixedFrameSource.Options()), defaults: defaults)
        #expect(model.unavailable && model.failure == failure)
    }

    /// About shows what the build's models carry (platform 8.4).
    @Test func theModelsLicenceRecordsReachAbout() {
        let services = CaptureServices.load(models: .success(LicensedModels()), developerMode: DeveloperMode(defaults: defaults))
        #expect(services.modelLicences == [LicensedModels.record])
    }

    // MARK: Support

    private func make(
        _ options: FixedFrameSource.Options = FixedFrameSource.Options(), models: any ModelProvider = StubModels()
    ) -> (model: CaptureModel, source: FixedFrameSource) {
        let lines = lines
        let log = Log(category: "Capture") { _, line in lines.append(line) }
        let services = CaptureServices.load(models: .success(models), developerMode: DeveloperMode(defaults: defaults), log: log)
        let source = FixedFrameSource(options: options)
        return (CaptureModel(services: services, source: source, defaults: defaults, log: log), source)
    }

    /// Waits for the shutter to be ready, taps it and gives the draft the review opens with.
    private func review(_ model: CaptureModel) async throws -> MealDraft {
        try await until { model.shutterReady }
        model.shutterTapped()
        try await until { if case .review = model.flow.state { true } else { false } }
        guard case .review(let draft) = model.flow.state else { throw TimedOut() }
        return draft
    }

    /// The red, green and blue of a photo's pixel.
    private static func pixel(at point: PixelPoint, of photo: Data) throws -> [UInt8] {
        let decoded = try PhotoDecoder.decode(photo)
        let index = (Int(point.y) * decoded.size.width + Int(point.x)) * 3
        return Array(decoded.rgb[index..<index + 3])
    }

    private static func holdsTop(_ model: CaptureModel) -> Bool {
        if case .live(.oblique, _?) = model.flow.state { true } else { false }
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

    /// The lines a log wrote, in order.
    private nonisolated final class Lines: Sendable {
        private let lines = Mutex<[String]>([])

        func append(_ line: String) {
            lines.withLock { $0.append(line) }
        }

        func events(_ event: String) -> [String] {
            lines.withLock { $0.filter { $0.hasPrefix("event=\(event) ") || $0 == "event=\(event)" } }
        }
    }

    /// The stub models, carrying a licence record.
    private nonisolated struct LicensedModels: ModelProvider {
        static let record = LicenceRecord(sources: [], strictest: [], note: "licence not recorded")

        let segmenter: any SegmenterModel = StubSegmenter()
        let depthCompletion: any DepthCompletionModel = StubDepthCompletion()
        let reconstruction: (any ReconstructionModel)? = nil
        let licences = [record]
    }

    /// The stub models, but the segmenter runs out of memory.
    private nonisolated struct FailingModels: ModelProvider {
        let segmenter: any SegmenterModel = FailingSegmenter()
        let depthCompletion: any DepthCompletionModel = StubDepthCompletion()
        let reconstruction: (any ReconstructionModel)? = StubReconstruction()
    }

    private nonisolated struct FailingSegmenter: SegmenterModel {
        struct OutOfMemory: EstimateError {
            let kind = "out of memory"
        }

        let identity = ModelIdentity(source: .stub, version: "failing")
        let foodListVersion = FoodList.version
        let inputSide = 641

        func scores(for input: LetterboxedImage) async throws -> ClassScores {
            throw OutOfMemory()
        }
    }
}
