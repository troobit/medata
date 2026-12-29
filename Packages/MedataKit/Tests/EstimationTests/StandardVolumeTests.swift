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
        var filled: Result<DepthImage, ModelFailure>?
        var threshold = 0.5
        var events = Recorder<String>()
        var onReconstruction: @Sendable () async -> Void = {}
        var onCompletion: @Sendable () async -> Void = {}

        func segmenter() throws -> any SegmenterModel { StubSegmenter() }

        func depthCompletion() throws -> (any DepthCompletionModel)? {
            filled.map { FakeCompletion(output: $0, events: events, onRun: onCompletion) }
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
        #expect(try await step.prepare(scene.request()) == VolumeModelOutput(runs: []))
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
        // One stored without `runs` opens too.
        let without = try JSONDecoder().decode(VolumeModelOutput.self, from: Data(#"{"models": [], "blobs": {"stereo": ""}}"#.utf8))
        #expect(without == VolumeModelOutput(blobs: ["stereo": Data()]))
        #expect(step.measure(request, decoded) == step.measure(request, output))
        #expect(try JSONDecoder().decode(VolumeRequest.self, from: JSONEncoder().encode(request)) == request)
    }

    // MARK: a shape model that gives no answer

    /// The shape models with one of them held at `gate`, whatever becomes of the task it runs in.
    private func models(_ scene: SceneRenderer, holding role: ModelRole, at gate: Gate) -> FakeModels {
        var models = models(scene)
        if role == .reconstruction { models.onReconstruction = { await gate.pass() } } else { models.onCompletion = { await gate.pass() } }
        return models
    }

    /// A wait whose limit is 20 ms for the run of that number, from 1, and out of reach for every other.
    private func wait(shortForRun number: Int) -> ModelWait {
        let asked = Recorder<Int>()
        return ModelWait {
            asked.add(1)
            return asked.all.count == number ? .milliseconds(20) : .seconds(600)
        }
    }

    /// The scene in 1-view, and in 2-view from 25° to the side. The two sessions differ, so no point is placed.
    private func requests(_ scene: SceneRenderer, depth: DepthMap?) -> [VolumeRequest] {
        let oneView = scene.request(depth: depth)
        var twoView = oneView
        twoView.path = .twoView
        twoView.oblique = SceneRenderer(solids: scene.solids, camera: .looking(from: 350, tilt: 25)).view(sessionGeneration: 1)
        return [oneView, twoView]
    }

    /// `output` is recorded as the results say, and is measured as a build without the models that gave no answer measures.
    private func expect(
        _ output: VolumeModelOutput, for request: VolumeRequest, _ scene: SceneRenderer, results: [(ModelRole, ModelRun.Result)]
    ) async throws {
        let runs = try #require(output.runs)
        #expect(runs.map(\.role) == results.map(\.0))
        #expect(runs.map(\.result) == results.map(\.1))
        let answered = results.filter { $0.1 == .answered }.map(\.0)
        #expect(output.models.map(\.role) == answered)

        var without = models(scene, hasReconstruction: answered.contains(.reconstruction))
        if !answered.contains(.depthCompletion) { without.filled = nil }
        let result = step(without).measure(request, output)
        #expect(result == (try await measured(request, without)))
        if request.top.depth != nil {
            #expect(result.chosen == .depth)
        } else {
            #expect(result.refusal == .noSurface)
        }
    }

    @Test func theEstimateGoesOnWithoutAShapeModelThatThrows() async throws {
        let scene = scene()
        for request in requests(scene, depth: scene.depthMap(size: half)) {
            var failing = models(scene)
            failing.shape = .failure(ModelFailure())
            try await expect(
                try await step(failing).prepare(request), for: request, scene, results: [(.reconstruction, .failed), (.depthCompletion, .answered)]
            )
            failing = models(scene)
            failing.filled = .failure(ModelFailure())
            try await expect(
                try await step(failing).prepare(request), for: request, scene, results: [(.reconstruction, .answered), (.depthCompletion, .failed)]
            )
        }
        for request in requests(scene, depth: nil) {
            var failing = models(scene)
            failing.shape = .failure(ModelFailure())
            try await expect(try await step(failing).prepare(request), for: request, scene, results: [(.reconstruction, .failed)])
        }
    }

    @Test(.timeLimit(.minutes(1))) func theEstimateGoesOnWithoutAShapeModelThatIsLate() async throws {
        let scene = scene()
        let cases: [(held: ModelRole, depth: DepthMap?, results: [(ModelRole, ModelRun.Result)])] = [
            // The late one still runs when the other is due.
            (.reconstruction, scene.depthMap(size: half), [(.reconstruction, .timeout), (.depthCompletion, .busy)]),
            (.depthCompletion, scene.depthMap(size: half), [(.reconstruction, .answered), (.depthCompletion, .timeout)]),
            (.reconstruction, nil, [(.reconstruction, .timeout)]),
        ]
        for (held, depth, results) in cases {
            for request in requests(scene, depth: depth) {
                let gate = Gate()
                defer { gate.open() }
                let step = StandardVolume(
                    models: models(scene, holding: held, at: gate), order: .default, wait: wait(shortForRun: held == .reconstruction ? 1 : 2)
                )
                let output = try await step.prepare(request)
                try await expect(output, for: request, scene, results: results)
                #expect(try #require(output.runs?.first { $0.result == .timeout }).milliseconds >= 20)
            }
        }
    }

    /// How a shape model comes to run on with nobody waiting for it.
    enum Left: CaseIterable {
        case late, closed
    }

    @Test(.timeLimit(.minutes(1)), arguments: Left.allCases, [false, true])
    func noShapeModelStartsWhileOneStillRunsAndTheNextStartsOnceItHasReturned(left: Left, throwing: Bool) async throws {
        let scene = scene()
        let gate = Gate()
        defer { gate.open() }
        let wait = wait(shortForRun: left == .late ? 1 : 0)
        var held = models(scene, holding: .reconstruction, at: gate)
        if throwing { held.shape = .failure(ModelFailure()) }
        let first = StandardVolume(models: held, order: .default, wait: wait)
        let withDepth = requests(scene, depth: scene.depthMap(size: half))
        let preparing = Task { try await first.prepare(withDepth[0]) }
        switch left {
        case .late: _ = try await preparing.value
        case .closed:
            while !held.events.all.contains("run reconstruction") { try await Task.sleep(for: .milliseconds(1)) }
            preparing.cancel()
            await #expect(throws: CancellationError.self) { try await preparing.value }
        }
        #expect(!held.events.all.contains("run completion"))

        // A later capture, by another step that shares the wait.
        let models = models(scene)
        let next = StandardVolume(models: models, order: .default, wait: wait)
        for request in withDepth {
            try await expect(try await next.prepare(request), for: request, scene, results: [(.reconstruction, .busy), (.depthCompletion, .busy)])
        }
        for request in requests(scene, depth: nil) {
            try await expect(try await next.prepare(request), for: request, scene, results: [(.reconstruction, .busy)])
        }
        #expect(!models.events.all.contains { $0.hasPrefix("run") })
        // A model the build does not carry is not due.
        let completionAlone = StandardVolume(models: self.models(scene, hasReconstruction: false), order: .default, wait: wait)
        #expect(try await completionAlone.prepare(withDepth[0]).runs?.map(\.role) == [.depthCompletion])

        gate.open()
        var results: [ModelRun.Result]?
        while results != [.answered, .answered] {
            try await Task.sleep(for: .milliseconds(1))
            results = try await next.prepare(withDepth[0]).runs?.map(\.result)
        }
        #expect(held.events.all.contains("release reconstruction"))
    }

    @Test(.timeLimit(.minutes(1))) func noModelStartsForACaptureClosedWhileTheLimitIsAsked() async throws {
        let scene = scene()
        let closed = Recorder<Bool>()
        // The first caller to ask is closed before it has its answer.
        let wait = ModelWait {
            if closed.all.isEmpty {
                closed.add(true)
                withUnsafeCurrentTask { $0?.cancel() }
            }
            return .seconds(30)
        }
        let models = models(scene)
        let step = StandardVolume(models: models, order: .default, wait: wait)
        let request = scene.request(depth: scene.depthMap(size: half))
        await #expect(throws: CancellationError.self) { try await Task { try await step.prepare(request) }.value }
        #expect(!models.events.all.contains { $0.hasPrefix("run") })
        // It holds back nothing.
        #expect(try await step.prepare(request).runs?.map(\.result) == [.answered, .answered])
    }

    @Test func oneShapeModelAloneHasThePlaceHoweverManyAskAtOnce() async {
        let wait = ModelWait()
        let claimed = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<200 { group.addTask { wait.claim(.reconstruction) } }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(claimed == 1)
        wait.release()
        #expect(wait.claim(.depthCompletion))
    }

    @Test func theLimitIsAskedAsEachRunStartsAndIsThirtySecondsWhereNoneIsGiven() async throws {
        let scene = scene()
        let models = models(scene)
        let before = Recorder<[String]>()
        let wait = ModelWait {
            before.add(models.events.all.filter { $0.hasPrefix("run") })
            return .seconds(600)
        }
        let output = try await StandardVolume(models: models, order: .default, wait: wait).prepare(scene.request(depth: scene.depthMap(size: half)))
        #expect(output.runs?.map(\.result) == [.answered, .answered])
        #expect(before.all == [[], ["run reconstruction"]])
        #expect(ModelWait.standard == .seconds(30))
    }

    @Test(.timeLimit(.minutes(1))) func eachModelsEndLineCarriesItsResultAndABusyOneHasNoStartLine() async throws {
        let scene = scene()
        let request = scene.request(depth: scene.depthMap(size: half))
        /// The model lines of one `prepare`, without the durations, each of which has to be there.
        func lines(_ models: FakeModels, wait: ModelWait = ModelWait()) async throws -> [String] {
            let lines = Recorder<String>()
            let log = Log(category: "Capture") { _, line in lines.add(line) }
            _ = try await StandardVolume(models: models, order: .default, wait: wait, log: log).prepare(request)
            return lines.all.map { $0.replacing(/ms=\d+/, with: "ms") }
        }
        func start(_ role: ModelRole) -> String { "event=model.start code=\(role.rawValue)" }
        func end(_ role: ModelRole, _ result: String) -> String { "event=model.end code=\(role.rawValue) ms result=\(result)" }

        #expect(try await lines(models(scene)) == [
            start(.reconstruction), end(.reconstruction, "answered"), start(.depthCompletion), end(.depthCompletion, "answered"),
        ])
        var failing = models(scene)
        failing.shape = .failure(ModelFailure())
        #expect(try await lines(failing) == [
            start(.reconstruction), end(.reconstruction, "failed"), start(.depthCompletion), end(.depthCompletion, "answered"),
        ])
        let gate = Gate()
        defer { gate.open() }
        #expect(try await lines(models(scene, holding: .reconstruction, at: gate), wait: wait(shortForRun: 1)) == [
            start(.reconstruction), end(.reconstruction, "timeout"), end(.depthCompletion, "busy"),
        ])
    }

    /// Whether the model runs on or ends with an error of its own when its task is cancelled.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func aCancelledPrepareEndsAtOnceAndRecordsNoFailedModel(runsOn: Bool) async throws {
        let scene = scene()
        let gate = Gate()
        defer { gate.open() }
        var models = models(scene, holding: .reconstruction, at: gate)
        if !runsOn {
            models.shape = .failure(ModelFailure())
            models.onReconstruction = { try? await Task.sleep(for: .seconds(600)) }
        }
        let step = step(models)
        let request = scene.request(depth: scene.depthMap(size: half))
        let preparing = Task { try await step.prepare(request) }
        while !models.events.all.contains("run reconstruction") { try await Task.sleep(for: .milliseconds(1)) }
        preparing.cancel()
        // The model that runs on is still held here.
        await #expect(throws: CancellationError.self) { try await preparing.value }
        #expect(!models.events.all.contains("run completion"))
    }

    @Test func aModelErrorsKindNamesTheModelAndTheCause() {
        #expect(ShapeModelError(role: .segmenter, cause: .failed).kind == "segmenter.failed")
        #expect(ShapeModelError(role: .segmenter, cause: .timeout).kind == "segmenter.timeout")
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

    @Test func onADishDepthAloneIsMeasuredFromTheLowPartOfTheRing() async throws {
        // Off the food, every image shows a dish that rises 0.6 mm for each mm beyond 48 from its middle.
        let scene = scene()
        func dish(_ size: PixelSize) -> [Float] {
            scene.cast(size).map { hit in
                let rise = max(0, (hit.point.x * hit.point.x + hit.point.z * hit.point.z).squareRoot() - 48) * 0.6
                return Float(hit.depth * (hit.food == nil ? 1 - rise / 350 : 1))
            }
        }
        let lens = scene.camera.lens
        let image = DepthImage(size: half, lens: lens.scaled(to: half), millimetres: dish(half))
        let depth = DepthMap(size: half, lens: image.lens, millimetres: dish(half), confidence: [UInt8](repeating: 2, count: half.count))
        var models = models(scene)
        (models.shape, models.filled) = (.success(Reconstruction(depth: image, reliability: 0.9)), .success(image))
        let result = try await measured(scene.request(depth: depth), models)
        // The factor is the ratio of distances over the food, so the plane's level does not enter it.
        #expect(near(result.depthScaleFactor, 1, within: 1e-6))
        let (byDepth, scaled) = (try #require(volume(result, .depth)), try #require(volume(result, .scaled)))
        #expect(byDepth > scaled * 1.05)
        #expect(near(volume(result, .fused), scaled, within: 1e-3))
        #expect(abs(byDepth - hemisphere.volume) < abs(scaled - hemisphere.volume))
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
