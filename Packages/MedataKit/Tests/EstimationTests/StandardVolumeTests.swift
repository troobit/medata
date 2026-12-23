import Foundation
import Platform
import Synchronization
import Testing
@testable import Estimation

/// `StandardVolume` with one photo (estimation design: Inside the volume step).
struct StandardVolumeTests {
    // MARK: fakes

    /// A reconstruction model that returns a depth image given to it, and says when it is let go.
    private final class FakeReconstruction: ReconstructionModel {
        let identity = ModelIdentity(source: .bundled, version: "shape-1")
        let scaleThreshold: Double
        let output: Result<Reconstruction, ModelFailure>
        let events: Recorder<String>
        let onRun: @Sendable () async -> Void

        init(threshold: Double, output: Result<Reconstruction, ModelFailure>, events: Recorder<String>, onRun: @escaping @Sendable () async -> Void) {
            scaleThreshold = threshold
            self.output = output
            self.events = events
            self.onRun = onRun
            events.add("load reconstruction")
        }

        deinit { events.add("release reconstruction") }

        func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
            events.add("run reconstruction")
            await onRun()
            return try output.get()
        }
    }

    private final class FakeCompletion: DepthCompletionModel {
        let identity = ModelIdentity(source: .host, version: "fill-2")
        let output: Result<DepthImage, ModelFailure>
        let events: Recorder<String>
        let onRun: @Sendable () async -> Void

        init(output: Result<DepthImage, ModelFailure>, events: Recorder<String>, onRun: @escaping @Sendable () async -> Void) {
            self.output = output
            self.events = events
            self.onRun = onRun
            events.add("load completion")
        }

        deinit { events.add("release completion") }

        func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
            events.add("run completion")
            await onRun()
            return try output.get()
        }
    }

    private struct ModelFailure: Error {}

    /// Fake shape models that return rendered depth images. Each call makes a new model, as a provider that loads one does.
    private struct FakeModels: ModelProvider {
        var shape: Result<Reconstruction, ModelFailure>?
        var filled: Result<DepthImage, ModelFailure>
        var threshold = 0.5
        var events = Recorder<String>()
        var onReconstruction: @Sendable () async -> Void = {}
        var onCompletion: @Sendable () async -> Void = {}

        func segmenter() throws -> any SegmenterModel { StubSegmenter() }

        func depthCompletion() throws -> (any DepthCompletionModel)? {
            FakeCompletion(output: filled, events: events, onRun: onCompletion)
        }

        func reconstruction() throws -> (any ReconstructionModel)? {
            shape.map { FakeReconstruction(threshold: threshold, output: $0, events: events, onRun: onReconstruction) }
        }
    }

    // MARK: scenes

    private let half = PixelSize(width: 240, height: 180)
    private let hemisphere = Solid(shape: .hemisphere(radius: 40), food: 0)

    private func scene(_ solids: [Solid]? = nil) -> SceneRenderer {
        SceneRenderer(solids: solids ?? [hemisphere], camera: .looking(from: 350))
    }

    /// Models that see the scene as it is, the reconstruction shrunk by `shrink`.
    private func models(_ scene: SceneRenderer, shrink: Double = 1, reliability: Double = 0.9, hasReconstruction: Bool = true) -> FakeModels {
        FakeModels(
            shape: hasReconstruction ? .success(Reconstruction(depth: scene.depthImage(DepthOptions(scale: shrink)), reliability: reliability)) : nil,
            filled: .success(scene.depthImage())
        )
    }

    private func step(_ models: FakeModels, order: EstimateOrder = .default) -> StandardVolume {
        StandardVolume(models: models, order: order)
    }

    private func measured(_ request: VolumeRequest, _ models: FakeModels, order: EstimateOrder = .default) async throws -> VolumeResult {
        let step = step(models, order: order)
        return step.measure(request, try await step.prepare(request))
    }

    private func volume(_ result: VolumeResult, _ method: MethodName, food: Int = 1) -> Double? {
        result.methods.first { $0.method == method }?.volumes[food]
    }

    private func near(_ value: Double?, _ expected: Double, within share: Double = 0.03) -> Bool {
        guard let value else { return false }
        return abs(value - expected) <= share * expected
    }

    // MARK: prepare

    @Test func prepareRunsTheReconstructionAlwaysAndTheCompletionOnlyWhenDepthIsUsable() async throws {
        let scene = scene()
        let models = models(scene)
        let step = step(models)

        let with = try await step.prepare(scene.request(depth: scene.depthMap(size: half)))
        #expect(Set(with.blobs.keys) == ["reconstruction", "completion"])
        #expect(with.models == [RecordedModel(.reconstruction, .bundled, "shape-1"), RecordedModel(.depthCompletion, .host, "fill-2")])

        for request in [
            scene.request(depth: nil),
            scene.request(depth: scene.depthMap(size: half), hasDepthSensor: false),
            scene.request(depth: scene.depthMap(size: half, DepthOptions(lowConfidence: { _, _ in true }))),
        ] {
            let without = try await step.prepare(request)
            #expect(Set(without.blobs.keys) == ["reconstruction"])
            #expect(without.models == [RecordedModel(.reconstruction, .bundled, "shape-1")])
        }
    }

    @Test func aBuildWithNoReconstructionModelPreparesTheCompletionAlone() async throws {
        let scene = scene()
        let step = step(models(scene, hasReconstruction: false))
        #expect(try await step.prepare(scene.request(depth: scene.depthMap(size: half))).blobs.keys.sorted() == ["completion"])
        #expect(try await step.prepare(scene.request()) == VolumeModelOutput())
    }

    @Test func theModelsRunOneAfterTheOtherAndTheFirstIsReleasedBeforeTheSecondLoads() async throws {
        let scene = scene()
        let models = models(scene)
        _ = try await step(models).prepare(scene.request(depth: scene.depthMap(size: half)))
        #expect(models.events.all == [
            "load reconstruction", "run reconstruction", "release reconstruction", "load completion", "run completion", "release completion",
        ])
    }

    @Test func theModelOutputRoundTripsThroughCodable() async throws {
        let scene = scene()
        let request = scene.request(depth: scene.depthMap(size: half))
        let step = step(models(scene))
        let output = try await step.prepare(request)
        let decoded = try JSONDecoder().decode(VolumeModelOutput.self, from: JSONEncoder().encode(output))
        #expect(decoded == output)
        #expect(step.measure(request, decoded) == step.measure(request, output))
        #expect(try JSONDecoder().decode(VolumeRequest.self, from: JSONEncoder().encode(request)) == request)
    }

    @Test func aShapeModelThatThrowsMakesPrepareThrowAnErrorWhoseKindNamesIt() async {
        let scene = scene()
        let request = scene.request(depth: scene.depthMap(size: half))
        var failing = models(scene)
        failing.shape = .failure(ModelFailure())
        await #expect(throws: ShapeModelError(role: .reconstruction, cause: .failed)) { try await step(failing).prepare(request) }
        #expect(ShapeModelError(role: .reconstruction, cause: .failed).kind == "reconstruction.failed")

        failing = models(scene)
        failing.filled = .failure(ModelFailure())
        await #expect(throws: ShapeModelError(role: .depthCompletion, cause: .failed)) { try await step(failing).prepare(request) }
        #expect(ShapeModelError(role: .depthCompletion, cause: .failed).kind == "depth_completion.failed")
    }

    /// The shape models with one of them held at `gate`, whatever becomes of the task it runs in.
    private func models(_ scene: SceneRenderer, holding role: ModelRole, at gate: Gate) -> FakeModels {
        var models = models(scene)
        if role == .reconstruction { models.onReconstruction = { await gate.pass() } } else { models.onCompletion = { await gate.pass() } }
        return models
    }

    @Test(.timeLimit(.minutes(1)), arguments: [ModelRole.reconstruction, .depthCompletion])
    func prepareThrowsAtTheLimitWhileTheModelStillRuns(role: ModelRole) async throws {
        let scene = scene()
        let gate = Gate()
        let models = models(scene, holding: role, at: gate)
        let step = StandardVolume(models: models, order: .default, limit: .milliseconds(200))
        await #expect(throws: ShapeModelError(role: role, cause: .timeout)) {
            try await step.prepare(scene.request(depth: scene.depthMap(size: half)))
        }
        // It runs on, and is let go when it returns.
        let released = role == .reconstruction ? "release reconstruction" : "release completion"
        #expect(!models.events.all.contains(released))
        gate.open()
        while !models.events.all.contains(released) { try await Task.sleep(for: .milliseconds(1)) }
    }

    @Test func aModelThatReturnsInsideTheLimitIsUsedAndTheLimitIsThirtySecondsWhereNoneIsGiven() async throws {
        let scene = scene()
        var slow = models(scene)
        slow.onReconstruction = { try? await Task.sleep(for: .milliseconds(20)) }
        // Far past the model's 20 ms, so that a loaded Mac does not reach it.
        let step = StandardVolume(models: slow, order: .default, limit: .seconds(600))
        let output = try await step.prepare(scene.request(depth: scene.depthMap(size: half)))
        #expect(output.models.map(\.role) == [.reconstruction, .depthCompletion])

        #expect(StandardVolume.modelLimit == .seconds(30))
        #expect(StandardVolume(models: slow, order: .default).limit == StandardVolume.modelLimit)
    }

    @Test(.timeLimit(.minutes(1))) func eachModelHasOneStartLineAndOneEndLineWithItsDurationWhateverBecameOfIt() async throws {
        let scene = scene()
        let request = scene.request(depth: scene.depthMap(size: half))
        /// The model lines of one `prepare`, each end line without its duration, and the durations.
        func lines(_ models: FakeModels, limit: Duration) async -> (lines: [String], durations: [Int]) {
            let lines = Recorder<String>()
            let log = Log(category: "Capture") { _, line in lines.add(line) }
            _ = try? await StandardVolume(models: models, order: .default, limit: limit, log: log).prepare(request)
            let parts = lines.all.map { $0.components(separatedBy: " ms=") }
            return (parts.map { $0[0] }, parts.compactMap { $0.count == 2 ? Int($0[1]) : nil })
        }
        let start = "event=model.start code=reconstruction", end = "event=model.end code=reconstruction"
        let completion = ["event=model.start code=depth_completion", "event=model.end code=depth_completion"]

        let returned = await lines(models(scene), limit: .seconds(30))
        #expect(returned.lines == [start, end] + completion)
        #expect(returned.durations.count == 2)

        var failing = models(scene)
        failing.shape = .failure(ModelFailure())
        let threw = await lines(failing, limit: .seconds(30))
        #expect(threw.lines == [start, end])
        #expect(threw.durations.count == 1)

        let gate = Gate()
        let late = await lines(models(scene, holding: .reconstruction, at: gate), limit: .milliseconds(200))
        gate.open()
        #expect(late.lines == [start, end])
        #expect(try #require(late.durations.first) >= 200)
    }

    @Test(.timeLimit(.minutes(1))) func aCancelledPrepareEndsAtOnceAndIsNotATimeout() async throws {
        let scene = scene()
        let gate = Gate()
        let models = models(scene, holding: .reconstruction, at: gate)
        let step = step(models)
        let request = scene.request()
        let preparing = Task { try await step.prepare(request) }
        while !models.events.all.contains("run reconstruction") { try await Task.sleep(for: .milliseconds(1)) }
        preparing.cancel()
        // The model is still held here.
        await #expect(throws: CancellationError.self) { try await preparing.value }
        gate.open()
    }

    @Test func aTimeoutsKindNamesItsModel() {
        #expect(ShapeModelError(role: .reconstruction, cause: .timeout).kind == "reconstruction.timeout")
        #expect(ShapeModelError(role: .depthCompletion, cause: .timeout).kind == "depth_completion.timeout")
    }

    // MARK: the method table

    @Test func withUsableDepthEveryOneViewMethodIsWorkedOutInTheTablesOrder() async throws {
        let scene = scene()
        let result = try await measured(scene.request(depth: scene.depthMap(size: half)), models(scene))
        #expect(result.methods.map(\.method) == [.depth, .fused, .scaled, .own])
        #expect(result.methods.allSatisfy { $0.mayBeChosen })
        for method in result.methods {
            #expect(near(method.volumes[1], hemisphere.volume))
        }
        #expect(result.chosen == .depth)
        #expect(result.refusal == nil)
        #expect(result.order == .default)
        #expect(result.surface == SurfaceFacts(kind: .resting, source: "depth", residual: result.surface?.residual))
        #expect(try #require(result.surface?.residual) < 0.1)
        #expect(result.depthCoverage == 1)
        #expect(near(result.depthScaleFactor, 1, within: 1e-3))
        #expect(result.ownScaleReliability == 0.9)
        // Straight down from 350 mm with a focal length of 350, a pixel at the surface is a millimetre.
        #expect(near(result.ownScale, 1, within: 1e-3))
        #expect(near(result.scaleAtSurface, 1, within: 1e-3))
        #expect(result.stereoPoints == nil)
        #expect(result.foodNotes.isEmpty)
        #expect(result.heightSteps == 0)
    }

    @Test func withoutUsableDepthOnlyOwnIsWorkedOut() async throws {
        let scene = scene()
        for request in [
            scene.request(depth: nil), scene.request(depth: scene.depthMap(size: half), hasDepthSensor: false),
            scene.request(depth: scene.depthMap(size: half, DepthOptions(lowConfidence: { x, _ in x < 200 }))),
        ] {
            let result = try await measured(request, models(scene))
            #expect(result.methods.map(\.method) == [.own])
            #expect(result.chosen == .own)
            #expect(near(volume(result, .own), hemisphere.volume))
            #expect(result.surface?.source == "reconstruction")
            #expect(result.depthScaleFactor == nil)
        }
        #expect(try await measured(scene.request(depth: nil), models(scene)).depthCoverage == nil)
    }

    @Test func ownMayBeChosenAtTheScaleThresholdAndNotJustBelow() async throws {
        let scene = scene()
        let at = try await measured(scene.request(), models(scene, reliability: 0.5))
        #expect(at.methods == [MethodVolumes(method: .own, volumes: at.methods[0].volumes, mayBeChosen: true)])
        #expect(at.chosen == .own)

        let below = try await measured(scene.request(), models(scene, reliability: 0.5.nextDown))
        #expect(below.methods.map(\.mayBeChosen) == [false])
        #expect(near(volume(below, .own), hemisphere.volume))
        #expect(below.chosen == nil)
        #expect(below.refusal == .noScale)

        // With usable depth it is worked out and recorded, and another method is chosen.
        let withDepth = try await measured(scene.request(depth: scene.depthMap(size: half)), models(scene, reliability: 0.1))
        #expect(withDepth.methods.map(\.mayBeChosen) == [true, true, true, false])
        #expect(withDepth.chosen == .depth)
    }

    @Test func scaledRecoversAKnownFactorFromAReconstructionShrunkByIt() async throws {
        let scene = scene()
        let result = try await measured(scene.request(depth: scene.depthMap(size: half)), models(scene, shrink: 0.8))
        #expect(near(result.depthScaleFactor, 1.25, within: 1e-3))
        #expect(near(volume(result, .scaled), hemisphere.volume))
        // At its own scale the reconstruction is 0.8 of the size, and 0.8³ of the volume.
        #expect(near(volume(result, .own), hemisphere.volume * 0.512))
        #expect(near(result.ownScale, 0.8, within: 1e-3))
    }

    /// Depth pixels over the left half of a food at the middle of the image.
    private let leftOfTheFood: (Int, Int) -> Bool = { x, y in x < 120 && x >= 90 && abs(y - 90) < 30 }
    private let box = Solid(shape: .box(width: 60, depth: 40, height: 30), food: 0)

    /// The map with one confidence over a patch, and every distance there multiplied by `scale`.
    private func patched(_ map: DepthMap, _ patch: (Int, Int) -> Bool, confidence: UInt8, scale: Float = 1) -> DepthMap {
        var (distances, confidences) = (map.distances, map.confidences)
        for y in 0..<map.size.height {
            for x in 0..<map.size.width where patch(x, y) {
                distances[y * map.size.width + x] *= scale
                confidences[y * map.size.width + x] = confidence
            }
        }
        return DepthMap(size: map.size, lens: map.lens, millimetres: distances, confidence: confidences)
    }

    @Test func depthTakesTheScaledImageOnlyAtFoodPixelsWithNoReadingAmongTheirFourNeighbours() async throws {
        // No reading over the left half of a box, where the sensor's own distances are far out. The
        // reconstruction, shrunk to 0.8, is right there and has a spike on the right half, where
        // depth has readings.
        let scene = scene([box])
        var distances = scene.depthImage(DepthOptions(scale: 0.8)).distances
        for y in 165..<195 {
            for x in 245..<262 { distances[y * 480 + x] *= 0.7 }
        }
        var models = models(scene)
        models.shape = .success(Reconstruction(depth: DepthImage(size: scene.camera.lens.size, lens: scene.camera.lens, millimetres: distances), reliability: 0.9))
        let depth = patched(scene.depthMap(size: half), leftOfTheFood, confidence: 1, scale: 0.7)
        let result = try await measured(scene.request(depth: depth), models)

        #expect(near(result.depthCoverage, 0.5, within: 0.05))
        #expect(near(result.depthScaleFactor, 1.25, within: 1e-3))
        // The whole box: the right half from depth and the left from the reconstruction at depth's scale.
        // The depth map is half the mask's size, so the box's edge is blended with the surface
        // beside it and reads a few per cent wide.
        #expect(near(volume(result, .depth), box.volume, within: 0.06))
        // The spike is in `scaled` and not in `depth`.
        #expect(try #require(volume(result, .scaled)) > box.volume * 1.1)
    }

    @Test func fusedAndDepthAgreeWhenTheCompletionIsOffsetFromTheSensor() async throws {
        // Decision 7: each fits its own plane at the surface pixels, so the offset is not height.
        let scene = scene()
        var models = models(scene)
        models.filled = .success(scene.depthImage(DepthOptions(offset: 5)))
        let result = try await measured(scene.request(depth: scene.depthMap(size: half)), models)
        let (depth, fused) = (try #require(volume(result, .depth)), try #require(volume(result, .fused)))
        // A food seen 5 mm farther away is 315 ÷ 310 larger across, which is 3 %. Measured from
        // depth's plane instead, the 5 mm over the food's 50 cm² would take 25 cm³, or 19 %.
        #expect(abs(depth - fused) < 0.05 * depth)
        #expect(near(fused, hemisphere.volume, within: 0.05))
    }

    // MARK: no reconstruction

    @Test func aBuildWithNoReconstructionWorksOutDepthAndFusedOnly() async throws {
        let scene = scene()
        let models = models(scene, hasReconstruction: false)
        let result = try await measured(scene.request(depth: scene.depthMap(size: half)), models)
        #expect(result.methods.map(\.method) == [.depth, .fused])
        #expect(result.chosen == .depth)
        #expect(result.depthScaleFactor == nil)
        #expect(result.ownScale == nil)
        #expect(result.ownScaleReliability == nil)

        // `depth` gives no point where the sensor gave no distance: half the box, not the whole. The
        // cut face adds a column of cells and the blended edge a little more.
        let boxed = self.scene([box])
        let holed = boxed.depthMap(size: half, DepthOptions(removed: leftOfTheFood))
        let partial = try await measured(boxed.request(depth: holed), self.models(boxed, hasReconstruction: false))
        #expect(near(volume(partial, .depth), box.volume / 2, within: 0.2))
        #expect(near(volume(partial, .fused), box.volume))
    }

    @Test func withNoReconstructionDepthTakesTheSensorsOwnDistanceAtAFoodPixelWithNoReading() async throws {
        let scene = scene()
        let models = models(scene, hasReconstruction: false)
        let middle: (Int, Int) -> Bool = { x, y in abs(x - 120) < 12 && abs(y - 90) < 12 }
        let whole = scene.depthMap(size: half)
        let read = try await measured(scene.request(depth: whole), models)
        let unsure = try await measured(scene.request(depth: patched(whole, middle, confidence: 1)), models)
        let empty = try await measured(scene.request(depth: patched(whole, middle, confidence: 1, scale: .nan)), models)

        // The food's highest part, at confidence 1, measures as it does at 2; with no distance it is not measured.
        let volume = try #require(volume(read, .depth))
        #expect(near(self.volume(unsure, .depth), volume, within: 0.005))
        #expect(try #require(self.volume(empty, .depth)) < 0.92 * volume)

        // Coverage is of the highest confidence alone, so the distance adds nothing to it (4.11).
        #expect(read.depthCoverage == 1)
        #expect(try #require(unsure.depthCoverage) < 0.95)
        #expect(unsure.depthCoverage == empty.depthCoverage)
    }

    @Test func aBuildWithNoReconstructionRefusesNoSurfaceWhenDepthIsNotUsable() async throws {
        let scene = scene()
        let result = try await measured(scene.request(depth: nil), models(scene, hasReconstruction: false))
        #expect(result.refusal == .noSurface)
        #expect(result.chosen == nil)
        #expect(result.methods.isEmpty)
        #expect(result.surface == nil)
    }

    // MARK: refusals

    @Test func noSurfaceCarriesTheDepthCoverage() async throws {
        // Readings on the food and nowhere round it.
        let scene = scene()
        let depth = scene.depthMap(size: half, DepthOptions(lowConfidence: { x, y in
            let (dx, dy) = (Double(x) - 119.5, Double(y) - 89.5)
            return (dx * dx + dy * dy).squareRoot() > 21
        }))
        let result = try await measured(scene.request(depth: depth), models(scene))
        #expect(result.refusal == .noSurface)
        #expect(result.chosen == nil)
        #expect(try #require(result.depthCoverage) > 0.9)
        #expect(result.ownScaleReliability == 0.9)
        #expect(result.surface == nil)
        #expect(result.methods.isEmpty)
    }

    @Test func unevenSurfaceCarriesTheSurfaceFacts() async throws {
        let scene = scene()
        let classes = scene.mask(size: half).indices
        let rippled = scene.depthImage(size: half).distances.enumerated().map { pixel, distance in
            classes[pixel] == 0 ? distance : distance + 60 * sin(Float(pixel % 240) * 0.8) * sin(Float(pixel / 240) * 0.8 + 1)
        }
        let depth = DepthMap(size: half, lens: scene.camera.lens.scaled(to: half), millimetres: rippled, confidence: [UInt8](repeating: 2, count: half.count))
        let result = try await measured(scene.request(depth: depth), models(scene))
        #expect(result.refusal == .unevenSurface)
        #expect(result.chosen == nil)
        #expect(result.surface?.kind == .resting)
        #expect(result.surface?.source == "depth")
        #expect(try #require(result.surface?.residual) > 20)
        #expect(result.methods.isEmpty)
    }

    @Test func noScaleCarriesEveryMethodWorkedOut() async throws {
        // The user's order is read, and nothing in it may be chosen: `own` is below its threshold.
        let scene = scene()
        let result = try await measured(scene.request(userOrder: [.own]), models(scene, reliability: 0.1))
        #expect(result.refusal == .noScale)
        #expect(result.chosen == nil)
        #expect(result.methods.map(\.method) == [.own])
        #expect(result.surface?.source == "reconstruction")
        #expect(result.order.setByUser)
        #expect(result.order.entries.first == .method(.own))
    }

    /// A food that does not stand above the surface: a disc painted on the mask, sunk 2 mm into the scene's depth image.
    private func sunkDisc(in scene: SceneRenderer, food: Int, x: Int, radius: Int) -> (mask: FoodMask, image: DepthImage) {
        var classes = scene.mask().indices
        var distances = scene.depthImage().distances
        for pixel in classes.indices where (pixel % 480 - x) * (pixel % 480 - x) + (pixel / 480 - 180) * (pixel / 480 - 180) < radius * radius {
            classes[pixel] = UInt8(food)
            distances[pixel] += 2
        }
        let size = scene.camera.lens.size
        return (FoodMask(size: size, photo: size, classes: classes), DepthImage(size: size, lens: scene.camera.lens, millimetres: distances))
    }

    @Test func noVolumeIsRefusedWhenNoFoodStandsAboveTheSurface() async throws {
        let scene = scene([])
        let disc = sunkDisc(in: scene, food: 0, x: 240, radius: 40)
        var request = scene.request()
        request.top.mask = disc.mask
        request.foods = [VolumeFood(number: 1, index: 0, kind: .solid)]
        var models = models(scene)
        models.shape = .success(Reconstruction(depth: disc.image, reliability: 0.9))
        let result = try await measured(request, models)
        #expect(result.refusal == .noVolume)
        #expect(result.chosen == nil)
        #expect(result.methods == [MethodVolumes(method: .own, volumes: [:], mayBeChosen: true)])
        #expect(result.surface?.kind == .resting)
    }

    // MARK: the order

    @Test func theChosenMethodFollowsTheBuildsOrderAndTheUsers() async throws {
        let scene = scene()
        let request = scene.request(depth: scene.depthMap(size: half))
        let shipped = EstimateOrder(version: "test", paths: [.oneView: PathOrder(entries: [.method(.scaled), .method(.depth)], bounds: ["scaled": 0.2])])
        let result = try await measured(request, models(scene), order: shipped)
        #expect(result.chosen == .scaled)
        #expect(result.order == shipped.paths[.oneView])

        var byUser = request
        byUser.userOrder = [.own, .fused]
        let users = try await measured(byUser, models(scene), order: shipped)
        #expect(users.chosen == .own)
        #expect(users.order.setByUser)
        #expect(users.order.entries == [.method(.own), .method(.fused), .method(.depth), .method(.scaled), .method(.card), .method(.stereo)])
        #expect(users.order.bounds == ["scaled": 0.2])
    }

    @Test func aBlendIsChosenByItsNameAndItsFactsAreItsFirstMethods() async throws {
        let scene = scene()
        let blend = OrderEntry.blend(MethodName("depth+own"), weights: [.own: 0.5, .depth: 0.5])
        let order = EstimateOrder(version: "test", paths: [.oneView: PathOrder(entries: [blend])])
        let result = try await measured(scene.request(depth: scene.depthMap(size: half)), models(scene, shrink: 0.8), order: order)
        #expect(result.chosen == MethodName("depth+own"))
        #expect(result.methods.map(\.method) == [.depth, .fused, .scaled, .own])
        // `depth` is the first of its methods in the table's order, so the scale is depth's, not the reconstruction's own.
        #expect(near(result.scaleAtSurface, 1, within: 1e-3))

        // Without usable depth one of its methods is not worked out, so it may not be chosen.
        let without = try await measured(scene.request(), models(scene), order: order)
        #expect(without.refusal == .noScale)
    }

    /// A method the table does not list (4.23): the completed surface from a plane 5 mm up.
    private struct Raised: VolumeMethod {
        let name = MethodName("raised")

        func surface(in capture: MethodCapture) -> MethodSurface? {
            guard let image = capture.completion, let plane = capture.surface.plane(through: image) else { return nil }
            return MethodSurface(depth: image, scale: 1, plane: Plane(normal: plane.normal, offset: plane.offset - 5), mayBeChosen: true)
        }
    }

    @Test func aMethodOutsideTheTableIsOneMoreRowAndIsChosenOnlyThroughTheOrder() async throws {
        let scene = scene([Solid(shape: .box(width: 60, depth: 40, height: 30), food: 0)])
        let request = scene.request(depth: scene.depthMap(size: half))
        func measure(_ order: EstimateOrder, _ request: VolumeRequest) async throws -> VolumeResult {
            let step = StandardVolume(models: models(scene), order: order, methods: StandardVolume.table + [Raised()])
            return step.measure(request, try await step.prepare(request))
        }

        let byDefault = try await measure(.default, request)
        #expect(byDefault.methods.map(\.method) == [.depth, .fused, .scaled, .own, MethodName("raised")])
        #expect(near(volume(byDefault, MethodName("raised")), 60))
        #expect(byDefault.chosen == .depth)

        let alone = EstimateOrder(version: "test", paths: [.oneView: PathOrder(entries: [.method(MethodName("raised"))])])
        #expect(try await measure(alone, request).chosen == MethodName("raised"))

        // The user's order gains it after the methods it names.
        var byUser = request
        byUser.userOrder = [.own]
        #expect(try await measure(.default, byUser).order.entries.last == .method(MethodName("raised")))
    }

    // MARK: liquids and steps

    @Test func aLiquidIsNotedMeasuredOrLeftOutAndHeightStepsAreTheChosenMethods() async throws {
        let milk = try #require(FoodList.index(of: "milk"))
        let water = try #require(FoodList.index(of: "water"))
        let scene = scene([
            Solid(shape: .box(width: 40, depth: 40, height: 30), x: -20, food: 0),
            Solid(shape: .box(width: 40, depth: 40, height: 15), x: 20, food: milk),
        ])
        // Water no deeper than the surface, away from the boxes.
        let puddle = sunkDisc(in: scene, food: water, x: 380, radius: 15)
        var request = scene.request()
        request.top.mask = puddle.mask
        request.foods = [0, water, milk].enumerated().map { VolumeFood(DetectedFood(number: $0 + 1, index: $1)) }
        #expect(request.foods.map(\.kind) == [.solid, .liquid, .liquid])
        var models = models(scene)
        models.shape = .success(Reconstruction(depth: puddle.image, reliability: 0.9))

        let result = try await measured(request, models)
        #expect(result.chosen == .own)
        #expect(result.foodNotes == [2: .liquidLeftOut, 3: .liquidMeasured])
        #expect(volume(result, .own, food: 2) == nil)
        #expect(near(volume(result, .own, food: 3), 24, within: 0.08))
        // The boxes differ by 15 mm and meet along 40 mm, which is 20 cells. Where the boundary
        // runs through a column of cells, cells along it can alternate and add a few pairs.
        #expect(result.heightSteps >= 18 && result.heightSteps <= 30)
    }

    // MARK: determinism

    @Test func measureTwiceGivesByteEqualResultsAndReadsNoPhotoPixels() async throws {
        let scene = scene()
        // The request's photo is no image at all.
        var request = scene.request(depth: scene.depthMap(size: half))
        request.top.photo = Data([1, 2, 3])
        let step = step(models(scene, shrink: 0.8))
        let output = try await step.prepare(request)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let first = try encoder.encode(step.measure(request, output))
        #expect(try encoder.encode(step.measure(request, output)) == first)
        let result = try JSONDecoder().decode(VolumeResult.self, from: first)
        #expect(result.chosen == .depth)
        #expect(result == step.measure(request, output))
    }

    @Test func theStubModelsGiveAVolumeByOwn() async throws {
        // The stubs' dome over the stub segmenter's disc, on a phone with no depth.
        let size = PixelSize(width: 480, height: 360)
        let lens = LensParameters(fx: 350, fy: 350, cx: 240, cy: 180, size: size)
        let disc = StubDisc(in: size)
        let classes = (0..<size.count).map { disc.reach(x: $0 % 480, y: $0 / 480) < 1 ? UInt8(0) : UInt8(FoodList.background) }
        let top = ViewInput(
            photo: Data(), size: size, lens: lens, pose: SceneCamera.looking(from: 350).pose, depth: nil,
            mask: FoodMask(size: size, photo: size, classes: classes)
        )
        let request = VolumeRequest(path: .oneView, top: top, foods: [VolumeFood(number: 1, index: 0, kind: .solid)], hasDepthSensor: false)
        let step = StandardVolume(models: StubModels(), order: .default)
        let output = try await step.prepare(request)
        #expect(output.models == [RecordedModel(.reconstruction, .stub, "stub")])
        let result = step.measure(request, output)
        #expect(result.chosen == .own)
        #expect(try #require(volume(result, .own)) > 100)
    }
}
