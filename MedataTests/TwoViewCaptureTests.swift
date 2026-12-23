import CoreGraphics
import Estimation
import Foundation
@testable import Medata
import Platform
import Synchronization
import Testing

/// The capture page's model through a 2-view capture on the fixed frame source (estimation tasks,
/// 24): the card detector, the photo pair, blanking, and tracking lost between the photos.
@MainActor
struct TwoViewCaptureTests {
    private struct Timeout: Error {}

    /// Counts the frames the card detector was run on.
    private final class Runs: Sendable {
        private let count = Mutex(0)

        var total: Int { count.withLock { $0 } }
        func add() { count.withLock { $0 += 1 } }
    }

    private let defaults: UserDefaults
    private let runs = Runs()

    init() throws {
        let suite = "two-view-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defaults.set(CapturePath.twoView.rawValue, forKey: CaptureDefaults.path)
        // The fixed frame looks straight down for both photos, so the oblique tilt is unlocked (13.9).
        DeveloperMode(defaults: defaults).isOn = true
        defaults.set(true, forKey: CaptureDefaults.obliqueTiltUnlocked)
    }

    private func model(_ source: FixedFrameSource) -> CaptureModel {
        let runs = runs
        var services = CaptureServices(
            models: StubModels(), foodDatabase: AppModels.foodDatabase, order: .default, developerMode: DeveloperMode(defaults: defaults),
            log: Log(category: "Capture") { _, _ in }, makeSource: { source }
        )
        services.camera = .fixed(true)
        services.defaults = defaults
        services.findCard = { image in
            runs.add()
            return CardDetector.detect(in: image)
        }
        let model = CaptureModel(services: services)
        // As the page reads the scene phase in the foreground.
        model.sceneActive(true)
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

    private func draft(_ model: CaptureModel) -> MealDraft? {
        if case .review(let draft) = model.flow.state { draft } else { nil }
    }

    /// Takes the top-down photo and waits for the oblique to be awaited.
    private func takeTop(_ model: CaptureModel) async throws {
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the top-down photo") { model.flow.awaiting == .oblique }
    }

    /// The grey of a photo's pixel at a place in the frame.
    private func grey(_ photo: Data, x: Int, y: Int) throws -> Int {
        let decoded = try PhotoDecoder.decode(photo)
        return Int(decoded.rgb[(y * decoded.size.width + x) * 3])
    }

    // MARK: the detector

    @Test func theDetectorFindsTheCardInTheFixedFrameAndNothingWithoutOne() throws {
        let image = try #require(FixedFrameSource(card: true).still)
        let found = try #require(CardDetector.detect(in: image))
        let card = FixedFrameSource.card
        #expect(found.points.count == 4)
        // Its corners are the card's, in pixels from the top-left corner, in order round the outline.
        for corner in [CGPoint(x: card.minX, y: card.minY), CGPoint(x: card.maxX, y: card.minY), CGPoint(x: card.maxX, y: card.maxY), CGPoint(x: card.minX, y: card.maxY)] {
            #expect(found.points.contains { abs($0.x - corner.x) < 3 && abs($0.y - corner.y) < 3 }, "\(found.points) lacks \(corner)")
        }
        #expect(CardPose.solve(found, lens: LensParameters(fx: 350, fy: 350, cx: 240, cy: 180, size: FixedFrameSource.size), pose: CameraPose(
            worldFromCamera: RigidTransform(xAxis: Vector3(1, 0, 0), yAxis: Vector3(0, 0, 1), zAxis: Vector3(0, -1, 0), translation: Vector3(0, 350, 0))
        )) != nil)

        // The disc of food is no card.
        #expect(CardDetector.detect(in: try #require(FixedFrameSource().still)) == nil)
    }

    // MARK: the photo pair

    @Test func aTwoViewCaptureWithACardKeepsItsCornersAndBlanksItInBothPhotos() async throws {
        let source = FixedFrameSource(card: true)
        let model = model(source)
        await model.appeared()
        model.setTorch(true)
        try await wait(for: "the shutter") { model.shutterEnabled }
        // With a depth sensor the detector does not run on the live view.
        #expect(runs.total == 0)
        model.shutterTapped()
        try await wait(for: "the top-down photo") { model.flow.awaiting == .oblique }
        #expect(model.heldTop != nil)
        #expect(runs.total == 1)

        try await wait(for: "the shutter at the oblique photo") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the review") { draft(model) != nil }
        // The torch stays as set through both photos (1.2).
        #expect(model.torchOn)
        #expect(source.torchOn)
        #expect(runs.total == 2)

        let draft = try #require(draft(model))
        let input = draft.input
        #expect(input.path == .twoView)
        #expect(input.oblique?.role == .oblique)
        let corners = try #require(input.card)
        let card = FixedFrameSource.card
        #expect(corners.points.contains { abs($0.x - card.minX) < 3 && abs($0.y - card.minY) < 3 })
        #expect(draft.artefacts.map(\.name) == ["top.heic", "top.depth", "top.mask.png", "oblique.heic", "oblique.depth", "oblique.mask.png", "card.json"])

        // The card is one flat grey in both stored photos; the table beside it is as it was.
        let (x, y) = (Int(card.midX), Int(card.midY))
        for photo in [input.top.photo, try #require(input.oblique?.photo)] {
            #expect(abs(try grey(photo, x: x, y: y) - Int(CardBlanking.grey)) <= 4)
            #expect(abs(try grey(photo, x: 40, y: 320) - 70) <= 4)
        }
        // The estimate has the card's method beside the others, and counts the points placed.
        #expect(draft.estimate.foods.first?.methods.map(\.method).contains(.card) == true)
        #expect(draft.estimate.stereoPoints != nil)
        #expect(draft.estimate.chosenMethod == .depth)
    }

    @Test func aTwoViewCaptureWithNoCardHasNoCornersAndItsPhotosAreNotBlanked() async throws {
        let model = model(FixedFrameSource())
        try await takeTop(model)
        try await wait(for: "the shutter at the oblique photo") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the review") { draft(model) != nil }
        let draft = try #require(draft(model))
        #expect(draft.input.card == nil)
        #expect(!draft.artefacts.map(\.name).contains("card.json"))
        let card = FixedFrameSource.card
        #expect(abs(try grey(draft.input.top.photo, x: Int(card.midX), y: Int(card.midY)) - 70) <= 4)
        #expect(draft.estimate.foods.first?.methods.map(\.method).contains(.card) == false)
    }

    // MARK: the card condition of the shutter

    @Test func withNoDepthSensorInTwoViewTheShutterWaitsForACard() async throws {
        let source = FixedFrameSource(hasDepthSensor: false)
        let model = model(source)
        await model.appeared()
        // Every other condition comes to hold, and the card's does not.
        try await wait(for: "the card's chip") {
            model.shutterTapped()
            return model.chip == .noCard
        }
        #expect(model.status == .blocked(.noCard))
        #expect(model.status?.text == "No card in view")
        #expect(!model.shutterEnabled)
        #expect(model.flow.awaiting == .topDown)

        source.showsCard = true
        try await wait(for: "the card to be seen") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the top-down photo") { model.flow.awaiting == .oblique }
        // The oblique photo waits for no card.
        source.showsCard = false
        try await Task.sleep(for: .seconds(1))
        #expect(model.shutterEnabled)
    }

    @Test func inOneViewNoDetectorRuns() async throws {
        defaults.set(CapturePath.oneView.rawValue, forKey: CaptureDefaults.path)
        let model = model(FixedFrameSource(card: true, hasDepthSensor: false))
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the review") { draft(model) != nil }
        #expect(runs.total == 0)
        #expect(draft(model)?.input.card == nil)
    }

    // MARK: tracking lost between the photos

    @Test func trackingLostBetweenThePhotosRefusesAndRetryReturnsToTheObliqueWithTheTopDownKept() async throws {
        let source = FixedFrameSource()
        let model = model(source)
        try await takeTop(model)
        let held = try #require(model.heldTop)

        source.tracking = false
        try await wait(for: "tracking to be lost") { model.tracking == .lost }
        #expect(model.status == .holdSteady)
        source.tracking = true
        try await wait(for: "tracking to return") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the refusal") {
            if case .refused = model.flow.state { true } else { false }
        }
        guard case .refused(let refusal, let kept) = model.flow.state else { return }
        #expect(refusal == .reason(.trackingLost))
        #expect(RefusalCopy.chip(refusal) == "tracking lost")
        #expect(kept != nil)

        // The session has not restarted, so the top-down photo is kept.
        model.retry()
        #expect(model.flow.awaiting == .oblique)
        #expect(model.heldTop?.image === held.image)
        try await wait(for: "the shutter at the oblique photo") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the review") { draft(model) != nil }
    }

    @Test func retryAfterTheSessionRestartedReturnsToTheTopDownPhoto() async throws {
        let source = FixedFrameSource()
        let model = model(source)
        try await takeTop(model)
        source.tracking = false
        try await wait(for: "tracking to be lost") { model.tracking == .lost }
        source.tracking = true
        try await wait(for: "tracking to return") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the refusal") {
            if case .refused = model.flow.state { true } else { false }
        }
        // Leaving and returning restarts the session; the refusal stays, and its photo can no longer be paired.
        model.sceneActive(false)
        model.sceneActive(true)
        try await wait(for: "the camera") { model.cameraState == .running }
        model.retry()
        #expect(model.flow.state == .live(awaiting: .topDown, heldTop: nil))
        #expect(model.heldTop == nil)
    }
}
