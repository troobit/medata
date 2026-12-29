import Foundation
import Platform
import Testing
@testable import Estimation

/// The estimator: the pipeline's stages, what it records and what it refuses (estimation design, Pipeline stages).
struct EstimatorTests {
    // MARK: doubles

    /// The volume step's test double: it returns the result given to it.
    private struct FixedVolumes: VolumeMeasuring {
        var result: VolumeResult
        var output = VolumeModelOutput(models: [RecordedModel(.reconstruction, .host, "shape-9")], blobs: ["reconstruction": Data([1, 2])])
        var failure: (any Error)?
        var prepared = Recorder<VolumeRequest>()

        func prepare(_ request: VolumeRequest) async throws -> VolumeModelOutput {
            prepared.add(request)
            if let failure { throw failure }
            return output
        }

        func measure(_ request: VolumeRequest, _ models: VolumeModelOutput) -> VolumeResult { result }
    }

    /// A segmenter that gives scores made by a rule over the pixels, whatever the photo shows.
    private struct RuleSegmenter: SegmenterModel {
        let identity = ModelIdentity(source: .bundled, version: "seg-1")
        let foodListVersion = FoodList.version
        let inputSide = 64
        var classAt: @Sendable (_ x: Int, _ y: Int, _ size: PixelSize) -> Int
        var fails = false
        var onRun: @Sendable () async -> Void = {}

        func scores(for input: LetterboxedImage) async throws -> ClassScores {
            await onRun()
            if fails { throw Unnamed() }
            let size = input.content
            var scores = [Float16](repeating: 0, count: FoodList.classCount * size.count)
            for y in 0..<size.height {
                for x in 0..<size.width {
                    scores[classAt(x, y, size) * size.count + y * size.width + x] = 10
                }
            }
            return ClassScores(classes: FoodList.classCount, size: size, photo: input.photo, scores: scores)
        }
    }

    private struct RuleModels: ModelProvider {
        var rule: RuleSegmenter

        func segmenter() throws -> any SegmenterModel { rule }
        func depthCompletion() throws -> (any DepthCompletionModel)? { StubDepthCompletion() }
        func reconstruction() throws -> (any ReconstructionModel)? { StubReconstruction() }
    }

    private struct Unnamed: Error {}

    private struct OutOfMemory: EstimateError {
        let kind = "out of memory"
    }

    private struct ThrowingObserver: AttemptObserver {
        func attemptStarted(_ input: CaptureInput, context: AttemptContext) async throws { throw Unnamed() }
        func started(_ stage: String, attempt: UUID) throws { throw Unnamed() }
        func attemptCancelled(attempt: UUID) throws { throw Unnamed() }
        func attemptFinished(_ record: AttemptRecord) throws { throw Unnamed() }
        func mealRecorded(attempt: UUID) throws { throw Unnamed() }
    }

    private struct CountingObserver: AttemptObserver {
        let seen = Recorder<UUID>()

        func attemptStarted(_ input: CaptureInput, context: AttemptContext) async { seen.add(input.attempt) }
        func started(_ stage: String, attempt: UUID) { seen.add(attempt) }
        func attemptCancelled(attempt: UUID) { seen.add(attempt) }
        func attemptFinished(_ record: AttemptRecord) { seen.add(record.input.attempt) }
        func mealRecorded(attempt: UUID) { seen.add(attempt) }
    }

    // MARK: fixtures

    private var database: FoodDatabase
    private let attempt = UUID()

    init() throws {
        database = try Fixtures.foodDatabase()
        let rice = try #require(database.foods.firstIndex { $0.id == "white_rice" })
        database.foods[rice].calibration["depth"] = CalibrationFactor(factor: 1.2, status: .calibrated, deviceVerified: false)
    }

    /// White rice on the left third and what the caller says on the right third, with background
    /// between them.
    private static func halves(right: Int) -> @Sendable (Int, Int, PixelSize) -> Int {
        { x, _, size in x < size.width / 3 ? 0 : x >= size.width * 2 / 3 ? right : FoodList.background }
    }

    private func input(
        path: CapturePath = .oneView, size: PixelSize = PixelSize(width: 64, height: 48), depth: DepthMap? = nil,
        userOrder: [MethodName]? = nil, tilt: Double = 0
    ) throws -> CaptureInput {
        let camera = SceneCamera.looking(from: 350, tilt: tilt, size: size, focal: 350.0 * Double(size.width) / 480)
        func frame(_ role: PhotoRole) throws -> CapturedFrame {
            CapturedFrame(
                role: role, takenAt: Date(timeIntervalSince1970: 1_800_000_000),
                photo: try TestPhoto.encode(TestPhoto.gradient(width: size.width, height: size.height), width: size.width, height: size.height, type: "public.png"),
                size: size, lens: camera.lens, pose: camera.pose, depth: role == .topDown ? depth : nil, sessionGeneration: 1,
                displayOrientation: .right
            )
        }
        return CaptureInput(
            attempt: attempt, path: path, top: try frame(.topDown), oblique: path == .twoView ? try frame(.oblique) : nil, card: nil,
            settings: CaptureSettings(path: path, hasDepthSensor: depth != nil, obliqueTiltUnlocked: false, estimateOrder: userOrder)
        )
    }

    /// Rice 100 cm³ and the second food 50 cm³, by `depth`.
    private func measured(order: PathOrder = .default) -> VolumeResult {
        VolumeResult(
            methods: [MethodVolumes(method: .depth, volumes: [1: 100, 2: 50], mayBeChosen: true)], chosen: .depth, order: order,
            surface: SurfaceFacts(kind: .resting, source: "depth", residual: 0), depthCoverage: 0.9, depthScaleFactor: 1.1, ownScale: 0.7,
            ownScaleReliability: 0.4, scaleAtSurface: 0.73
        )
    }

    private func estimator(
        _ volumes: FixedVolumes, right: Int = 2, order: EstimateOrder = .default, segmenterFails: Bool = false, database: FoodDatabase? = nil,
        log: Log = Log(category: "Capture"), now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) -> Estimator {
        Estimator(
            models: RuleModels(rule: RuleSegmenter(classAt: Self.halves(right: right), fails: segmenterFails)), foodDatabase: database ?? self.database,
            order: order, volume: volumes, buildStamp: "abc1234-20261223-101500", now: now, log: log
        )
    }

    private func estimate(_ outcome: EstimateOutcome) throws -> Estimate {
        guard case .estimate(let estimate) = outcome else {
            Issue.record("not an estimate: \(outcome)")
            throw Unnamed()
        }
        return estimate
    }

    private func near(_ value: Double?, _ expected: Double) -> Bool {
        value.map { abs($0 - expected) < 1e-9 } ?? false
    }

    // MARK: the estimate

    @Test func theSameCaptureGivesByteEqualOutcomes() async throws {
        let estimator = estimator(FixedVolumes(result: measured()))
        let input = try input()
        let outputs = try await estimator.runModels(input)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let first = try encoder.encode(estimator.estimate(input, outputs))
        #expect(try encoder.encode(estimator.estimate(input, outputs)) == first)

        // The recorded inputs replay to the same outcome after a round trip through their encoded forms.
        let replayedInput = try JSONDecoder().decode(CaptureInput.self, from: encoder.encode(input))
        let replayedOutputs = try JSONDecoder().decode(ModelOutputs.self, from: encoder.encode(outputs))
        #expect(replayedOutputs == outputs)
        #expect(try encoder.encode(estimator.estimate(replayedInput, replayedOutputs)) == first)
        #expect(try JSONDecoder().decode(EstimateOutcome.self, from: first) == estimator.estimate(input, outputs))
    }

    /// What could have been chosen is on the attempt, and not in the estimate (training 14.3).
    @Test func theAttemptHoldsTheMethodsThatCouldBeChosen() async throws {
        var result = measured()
        result.methods.append(MethodVolumes(method: .own, volumes: [1: 90, 2: 40], mayBeChosen: false))
        #expect(await estimator(FixedVolumes(result: result)).run(try input()).choosable == [.depth])

        result.methods[0].mayBeChosen = false
        result.refusal = .noScale
        #expect(await estimator(FixedVolumes(result: result)).run(try input()).choosable == [])
        #expect(await estimator(FixedVolumes(result: result), segmenterFails: true).run(try input()).choosable == [])
    }

    @Test func aFoodWithNoFibreLeavesTheRowsFibreAbsent() async throws {
        var database = database
        database.foods[FoodList["white_rice"]].fibre = nil
        let record = await estimator(FixedVolumes(result: measured()), database: database).run(try input())
        let estimate = try estimate(record.outcome)
        #expect(estimate.foods[0].fibre == nil && estimate.foods[0].composition?.fibre == nil)
        #expect(estimate.foods[0].protein != nil)
        #expect(estimate.foods[1].fibre != nil)
        #expect(try JSONDecoder().decode(EstimateOutcome.self, from: JSONEncoder().encode(record.outcome)) == record.outcome)
    }

    @Test func massIsCalibratedVolumeTimesDensityAndEachNutrientMassTimesItsValue() async throws {
        let record = await estimator(FixedVolumes(result: measured())).run(try input())
        let estimate = try estimate(record.outcome)
        let rice = try #require(database.food("white_rice"))
        let pasta = try #require(database.food("pasta"))

        #expect(estimate.foods.map(\.number) == [1, 2])
        #expect(estimate.foods.map(\.name) == ["White rice", "Pasta"])
        #expect(estimate.foods.map(\.food) == ["white_rice", "pasta"])
        let first = estimate.foods[0]
        // 100 cm³ × 1.2 × 0.73 g/cm³, unrounded.
        #expect(first.volume == 100)
        #expect(first.mass == 100 * 1.2 * rice.density.value)
        let mass = try #require(first.mass)
        #expect(first.carbohydrate == mass * rice.carbohydrate.value / 100)
        #expect(first.protein == mass * rice.protein.value / 100)
        #expect(first.fat == mass * rice.fat.value / 100)
        #expect(first.fibre == mass * (try #require(rice.fibre)).value / 100)
        #expect(first.energy == mass * rice.energy.value / 100)
        #expect(first.composition == Composition(rice))
        #expect(first.composition?.density.source == rice.density.source)
        #expect(first.density == rice.density.value)
        #expect(first.methods == [FoodMethod(method: .depth, volume: 100, factor: 1.2, status: .calibrated, deviceVerified: false)])
        // Pasta has no factor for `depth`: 1, and no status.
        #expect(estimate.foods[1].mass == 50 * pasta.density.value)
        #expect(estimate.foods[1].methods == [FoodMethod(method: .depth, volume: 50, factor: 1, status: nil, deviceVerified: nil)])

        #expect(near(estimate.totals.carbohydrate, mass * 0.311 + 29 * 0.329))
        #expect(near(estimate.totals.plateMass, mass + 29))
        #expect(estimate.totals == MealState(estimate: estimate, database: database).totals)
        #expect(near(estimate.total(by: .depth), try #require(estimate.totals.carbohydrate)))
    }

    @Test func theEstimateRecordsTheCaptureTheModelsAndTheBuild() async throws {
        let record = await estimator(FixedVolumes(result: measured())).run(try input(userOrder: [.own, .depth]))
        let estimate = try estimate(record.outcome)
        #expect(estimate.path == .oneView)
        #expect(estimate.chosenMethod == .depth)
        #expect(estimate.order == measured().order)
        #expect(estimate.surface == SurfaceFacts(kind: .resting, source: "depth", residual: 0))
        #expect(estimate.depthCoverage == 0.9)
        #expect(estimate.depthScaleFactor == 1.1)
        #expect(estimate.ownScale == 0.7)
        #expect(estimate.ownScaleReliability == 0.4)
        #expect(estimate.stereoPoints == nil)
        #expect(estimate.degraded == nil)
        #expect(!estimate.unsupportedLiquid)
        #expect(!estimate.stub)
        #expect(estimate.models == [RecordedModel(.segmenter, .bundled, "seg-1"), RecordedModel(.reconstruction, .host, "shape-9")])
        #expect(estimate.foodListVersion == FoodList.version)
        #expect(estimate.foodDatabaseEdition == database.edition)
        #expect(estimate.buildStamp == "abc1234-20261223-101500")
        #expect(estimate.segmenterInputSide == 64)
        #expect(estimate.photoSize == PixelSize(width: 64, height: 48))
        #expect(estimate.top == record.modelOutputs?.foods.top)
        #expect(estimate.oblique == nil)
        #expect(abs(estimate.tiltDeviationTop) < 1e-6)
        #expect(estimate.tiltDeviationOblique == nil)
        // Each food keeps its other foods: five of its own kind, itself left out.
        #expect(estimate.foods[0].others.count == 5)
        #expect(!estimate.foods[0].others.map(\.index).contains(0))

        // The volume step is asked with the capture's own settings.
        #expect(record.context == AttemptContext(
            foodDatabase: try database.encoded(), foodDatabaseEdition: database.edition, order: .default, foodListVersion: FoodList.version,
            buildStamp: "abc1234-20261223-101500"
        ))
        #expect(try FoodDatabase.decode(record.context.foodDatabase) == database)
    }

    @Test func theVolumeStepIsAskedWithTheCapturesMasksFoodsAndSettings() async throws {
        let volumes = FixedVolumes(result: measured())
        let input = try input(userOrder: [.own, .depth])
        let record = await estimator(volumes).run(input)
        let request = try #require(volumes.prepared.all.first)
        #expect(request.path == .oneView)
        #expect(request.top == ViewInput(input.top, mask: try #require(record.modelOutputs?.foods.top)))
        #expect(request.foods == [VolumeFood(number: 1, index: 0, kind: .solid), VolumeFood(number: 2, index: 2, kind: .solid)])
        #expect(!request.hasDepthSensor)
        #expect(request.userOrder == [.own, .depth])
    }

    @Test func confidenceIsTheGeometricMeanOfItsFactorsAndTheTierFollowsTheValue() async throws {
        let record = await estimator(FixedVolumes(result: measured())).run(try input())
        let estimate = try estimate(record.outcome)
        #expect(estimate.factors.map(\.name) == ["segmentation", "view", "scale", "surface", "occlusion", "tilt"])
        let segmentation = try #require(estimate.segmentationFactor)
        #expect(segmentation > 0.99)
        // 1-view, depth at 90 % coverage, a flat resting surface, no height step, no tilt.
        #expect(near(estimate.geometryFactor, 0.9))
        #expect(near(estimate.confidence, (segmentation * 0.9).squareRoot()))
        #expect(estimate.tier == .high)
        #expect(estimate.tierBound == nil)
    }

    @Test func theTierComesFromTheBoundForThePathAndTheChosenEntryAndTheBoundIsKept() async throws {
        // 0.5 × the total of about 35.6 g is under 20 g: Moderate, where the value alone gives High.
        let bounded = PathOrder(entries: [.method(.depth)], bounds: ["depth": 0.5])
        let record = await estimator(FixedVolumes(result: measured(order: bounded))).run(try input())
        let estimate = try estimate(record.outcome)
        #expect(estimate.tier == .moderate)
        #expect(estimate.tierBound == 0.5)
        #expect(near(estimate.confidence, (try #require(estimate.segmentationFactor) * 0.9).squareRoot()))

        // A bound for another entry is not this one's.
        let other = PathOrder(entries: [.method(.depth)], bounds: ["own": 0.5])
        let unbounded = try self.estimate(await estimator(FixedVolumes(result: measured(order: other))).run(try input()).outcome)
        #expect(unbounded.tier == .high)
        #expect(unbounded.tierBound == nil)
    }

    @Test func anUnknownFoodCaptureGivesOneRowWithVolumeAndNoMassAndIsNotRefused() async throws {
        let result = VolumeResult(
            methods: [MethodVolumes(method: .own, volumes: [1: 90], mayBeChosen: true)], chosen: .own, order: .default,
            surface: SurfaceFacts(kind: .resting, source: "reconstruction", residual: 1)
        )
        let unknown = Estimator(
            models: RuleModels(rule: RuleSegmenter { x, _, size in x < size.width / 2 ? FoodList.unknownFood : FoodList.background }),
            foodDatabase: database, order: .default, volume: FixedVolumes(result: result)
        )
        let estimate = try estimate(await unknown.run(try input()).outcome)
        let row = try #require(estimate.foods.first)
        #expect(estimate.foods.count == 1)
        #expect(row.name == "Unknown food")
        #expect(row.food == nil)
        #expect(row.kind == .unknown)
        #expect(row.volume == 90)
        #expect(row.mass == nil)
        #expect([row.carbohydrate, row.protein, row.fat, row.fibre, row.energy].allSatisfy { $0 == nil })
        #expect(row.composition == nil)
        #expect(row.others.isEmpty)
        #expect(estimate.totals == Totals())
        #expect(estimate.confidence != nil)
        #expect(Signals.of(MealState(estimate: estimate, database: database)) == [.unknownRegion])
    }

    @Test func anUnfamiliarMethodAndFiveMethodsAreRecordedWhole() async throws {
        let mesh = MethodName("lidar-mesh")
        let names: [MethodName] = [.depth, .fused, .scaled, mesh, .own]
        var result = measured()
        result.methods = names.enumerated().map { index, name in
            // The second food has no volume by `scaled`.
            MethodVolumes(method: name, volumes: name == .scaled ? [1: 130] : [1: 100 + Double(index) * 10, 2: 50 + Double(index)], mayBeChosen: name != .own)
        }
        result.chosen = mesh
        result.order = PathOrder(entries: [.method(mesh), .method(.depth)])
        var database = database
        database.foods[0].calibration["lidar-mesh"] = CalibrationFactor(factor: 0.9, status: .uncalibrated, deviceVerified: false)
        let estimator = Estimator(
            models: RuleModels(rule: RuleSegmenter(classAt: Self.halves(right: 2))), foodDatabase: database, order: .default,
            volume: FixedVolumes(result: result)
        )
        let estimate = try estimate(await estimator.run(try input()).outcome)

        #expect(estimate.chosenMethod == mesh)
        #expect(estimate.foods[0].methods == [
            FoodMethod(method: .depth, volume: 100, factor: 1.2, status: .calibrated, deviceVerified: false),
            FoodMethod(method: .fused, volume: 110, factor: 1, status: nil, deviceVerified: nil),
            FoodMethod(method: .scaled, volume: 130, factor: 1, status: nil, deviceVerified: nil),
            FoodMethod(method: mesh, volume: 130, factor: 0.9, status: .uncalibrated, deviceVerified: false),
            FoodMethod(method: .own, volume: 140, factor: 1, status: nil, deviceVerified: nil),
        ])
        #expect(estimate.foods[1].methods.map(\.method) == names)
        #expect(estimate.foods[1].methods.map(\.volume) == [50, 51, nil, 53, 54])
        // The figures shown are the unfamiliar method's, with its own factor.
        #expect(estimate.foods[0].volume == 130)
        #expect(estimate.foods[0].mass == 130 * 0.9 * 0.73)
        // An unlisted method takes the scale factor 0.35.
        #expect(estimate.factors.first { $0.name == "scale" }?.value == 0.35)
        for name in names {
            #expect(estimate.total(by: name) != nil)
        }
    }

    // MARK: refusals and failures

    @Test func noFoodIsRefusedBeforeTheVolumeStepWithThePartialEstimate() async throws {
        let volumes = FixedVolumes(result: measured())
        let lines = Recorder<String>()
        let none = Estimator(
            models: RuleModels(rule: RuleSegmenter { _, _, _ in FoodList.background }), foodDatabase: database, order: .default, volume: volumes,
            log: Log(category: "Capture") { _, line in lines.add(line) }
        )
        let refused = await none.run(try input())
        guard case .refused(.noFood, let partial?) = refused.outcome else {
            Issue.record("not refused for no food: \(refused.outcome)")
            return
        }
        #expect(partial.foods.isEmpty)
        #expect(partial.chosenMethod == nil)
        #expect(partial.confidence == nil)
        #expect(partial.tier == nil)
        #expect(partial.models == [RecordedModel(.segmenter, .bundled, "seg-1")])
        #expect(partial.top == refused.modelOutputs?.foods.top)
        #expect(volumes.prepared.all.isEmpty)
        #expect(refused.modelOutputs?.volume == nil)
        #expect(refused.durations.map(\.stage) == [.segmentTop, .foods])
        #expect(lines.all.last == "event=estimate.refused id=\(attempt.uuidString) code=noFood")
    }

    @Test func aRefusalFromTheVolumeStepKeepsWhatWasWorkedOut() async throws {
        var result = VolumeResult(
            methods: [MethodVolumes(method: .own, volumes: [1: 80, 2: 40], mayBeChosen: false)], order: .default, refusal: .noScale,
            surface: SurfaceFacts(kind: .surrounding, source: "reconstruction", residual: 3), ownScale: 0.7, ownScaleReliability: 0.2
        )
        let record = await estimator(FixedVolumes(result: result)).run(try input())
        guard case .refused(.noScale, let partial?) = record.outcome else {
            Issue.record("not refused for no scale: \(record.outcome)")
            return
        }
        #expect(partial.surface == result.surface)
        #expect(partial.ownScaleReliability == 0.2)
        #expect(partial.chosenMethod == nil)
        #expect(partial.foods.map(\.name) == ["White rice", "Pasta"])
        #expect(partial.foods[0].methods == [FoodMethod(method: .own, volume: 80, factor: 1, status: nil, deviceVerified: nil)])
        #expect(partial.foods.allSatisfy { $0.volume == nil && $0.mass == nil && $0.carbohydrate == nil })
        #expect(partial.totals == Totals())
        #expect(partial.confidence == nil)
        #expect(record.durations.map(\.stage) == [.segmentTop, .foods, .volumePrepare, .volumeMeasure])

        for reason in [RefusalReason.noSurface, .unevenSurface, .noCard, .noVolume] {
            result.refusal = reason
            let outcome = await estimator(FixedVolumes(result: result)).run(try input()).outcome
            guard case .refused(reason, _) = outcome else {
                Issue.record("not refused for \(reason): \(outcome)")
                continue
            }
        }
    }

    @Test func aThrowGivesFailedWithItsKind() async throws {
        let lines = Recorder<String>()
        let log = Log(category: "Capture") { _, line in lines.add(line) }

        var volumes = FixedVolumes(result: measured())
        volumes.failure = OutOfMemory()
        let named = await estimator(volumes, log: log).run(try input())
        #expect(try failure(named.outcome).kind == "out of memory")
        #expect(named.modelOutputs == nil)
        // The stage that threw still has its end line and its duration.
        #expect(named.durations.map(\.stage) == [.segmentTop, .foods, .volumePrepare])
        #expect(lines.all.last == "event=estimate.failed id=\(attempt.uuidString) code=out of memory")

        volumes.failure = Unnamed()
        #expect(try failure(await estimator(volumes, log: log).run(try input()).outcome).kind == nil)
        #expect(lines.all.last == "event=estimate.failed id=\(attempt.uuidString) code=none")

        #expect(try failure(await estimator(FixedVolumes(result: measured()), segmenterFails: true).run(try input()).outcome).kind == "segmenter.failed")
    }

    private func failure(_ outcome: EstimateOutcome) throws -> (kind: String?, partial: Estimate?) {
        guard case .failed(let kind, let partial) = outcome else {
            Issue.record("not a failure: \(outcome)")
            throw Unnamed()
        }
        return (kind, partial)
    }

    /// 12.8: the capture, the build and the models that answered, with no food found in either photo.
    @Test(arguments: [CapturePath.oneView, .twoView])
    func aFailureHoldsWhatIsKnownOfTheCapture(path: CapturePath) async throws {
        let input = try input(path: path, userOrder: [.own])
        let outcome = await estimator(FixedVolumes(result: measured()), segmenterFails: true).run(input).outcome
        let partial = try #require(try failure(outcome).partial)
        #expect(outcome.allowsRemote)
        #expect(partial.path == path && partial.order == EstimateOrder.default.path(path, userOrder: [.own]))
        #expect(partial.tiltDeviationTop == CaptureFacts(input).tiltDeviationTop)
        #expect(partial.tiltDeviationOblique == CaptureFacts(input).tiltDeviationOblique)
        #expect(partial.foodListVersion == FoodList.version && partial.foodDatabaseEdition == database.edition)
        #expect(partial.buildStamp == "abc1234-20261223-101500")
        #expect(partial.segmenterInputSide == 64 && partial.photoSize == input.top.size)
        #expect(partial.models.isEmpty && partial.foods.isEmpty && partial.totals == Totals() && !partial.unsupportedLiquid)
        // At the size the segmenter's own mask would have.
        let size = PixelSize(width: 64, height: 48)
        let empty = FoodMask(size: size, photo: size, classes: [UInt8](repeating: UInt8(FoodList.background), count: size.count))
        #expect(partial.top == empty)
        #expect(partial.oblique == (path == .twoView ? empty : nil))
        #expect(try JSONDecoder().decode(EstimateOutcome.self, from: JSONEncoder().encode(outcome)) == outcome)

        // The segmenter answered where a later step failed.
        var volumes = FixedVolumes(result: measured())
        volumes.failure = OutOfMemory()
        let later = try #require(try failure(await estimator(volumes).run(input).outcome).partial)
        #expect(later.models == [RecordedModel(.segmenter, .bundled, "seg-1")])
        #expect(later.top == empty)
    }

    @Test func aPhotoThatCannotBeReadLeavesNothingToAskAbout() async throws {
        let estimator = estimator(FixedVolumes(result: measured()))
        var top = try input(path: .twoView)
        top.top.photo = Data([1, 2, 3])
        var oblique = try input(path: .twoView)
        oblique.oblique?.photo = Data([1, 2, 3])
        for unreadable in [top, oblique] {
            let outcome = await estimator.run(unreadable).outcome
            #expect(outcome == .failed(kind: "photo.unreadable", partial: nil))
            #expect(!outcome.allowsRemote)
        }
    }

    @Test func aStoredFailureWithNoPartialDecodes() throws {
        func decoded(_ json: String) throws -> EstimateOutcome { try JSONDecoder().decode(EstimateOutcome.self, from: Data(json.utf8)) }
        #expect(try decoded(#"{"failed":{"kind":"segmenter.failed"}}"#) == .failed(kind: "segmenter.failed", partial: nil))
        #expect(try decoded(#"{"failed":{}}"#) == .failed(kind: nil, partial: nil))
    }

    /// The estimator with a segmenter that does `onRun` at each photo, and stub shape models.
    private func estimator(wait: ModelWait, onSegmenter onRun: @escaping @Sendable () async -> Void) -> Estimator {
        let rule = RuleSegmenter(classAt: Self.halves(right: 2), onRun: onRun)
        return Estimator(models: RuleModels(rule: rule), foodDatabase: database, order: .default, wait: wait)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [CapturePath.oneView, .twoView])
    func aLateSegmenterEndsTheEstimateOnEitherPhotoAndHoldsBackNoShapeModel(path: CapturePath) async throws {
        let (runs, asked, gate) = (Recorder<Int>(), Recorder<Int>(), Gate())
        defer { gate.open() }
        // The segmenter is held at the last photo of the path, whose run alone has a short limit.
        let last = path == .oneView ? 1 : 2
        let wait = ModelWait {
            asked.add(1)
            return asked.all.count == last ? .milliseconds(20) : .seconds(600)
        }
        let estimator = estimator(wait: wait) {
            runs.add(1)
            if runs.all.count == last { await gate.pass() }
        }
        let late = await estimator.run(try input(path: path))
        #expect(try failure(late.outcome).kind == "segmenter.timeout")
        #expect(late.outcome.allowsRemote)
        #expect(late.modelOutputs == nil)
        #expect(late.durations.map(\.stage) == (path == .oneView ? [.segmentTop] : [.segmentTop, .segmentOblique]))
        #expect(asked.all.count == last)

        // It is still held here.
        let next = await estimator.run(try input())
        #expect(next.modelOutputs?.volume?.runs?.map(\.result) == [.answered])
    }

    @Test(.timeLimit(.minutes(1))) func aCaptureClosedWhileTheSegmenterRunsIsCancelledAndNotAFailedModel() async throws {
        let (runs, gate) = (Recorder<Int>(), Gate())
        defer { gate.open() }
        let estimator = estimator(wait: ModelWait()) {
            runs.add(1)
            await gate.pass()
        }
        let input = try input()
        let running = Task { try await estimator.runModels(input) }
        while runs.all.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        running.cancel()
        await #expect(throws: CancellationError.self) { try await running.value }
    }

    // MARK: stages

    @Test func eachStageReportsItsStartAndLogsItsStartAndEndInTheTablesOrder() async throws {
        let lines = Recorder<String>()
        let started = Recorder<Stage>()
        let ticks = Recorder<Int>()
        let origin = ContinuousClock.now
        // Every reading of the clock is 5 ms after the last, so every stage takes 5 ms.
        let now: @Sendable () -> ContinuousClock.Instant = {
            ticks.add(1)
            return origin + .milliseconds(5 * ticks.all.count)
        }
        let estimator = estimator(FixedVolumes(result: measured()), log: Log(category: "Capture") { _, line in lines.add(line) }, now: now)

        let one = await estimator.run(try input()) { started.add($0) }
        let stages: [Stage] = [.segmentTop, .foods, .volumePrepare, .volumeMeasure, .nutrients, .confidence]
        #expect(started.all == stages)
        #expect(one.durations == stages.map { StageDuration(stage: $0, milliseconds: 5) })
        // Then where each model's output came from (15.1).
        #expect(lines.all == stages.flatMap { stage in
            ["event=stage.start id=\(attempt.uuidString) code=\(stage.rawValue)", "event=stage.end id=\(attempt.uuidString) code=\(stage.rawValue) ms=5"]
        } + [
            "event=estimate.model id=\(attempt.uuidString) code=segmenter source=bundled",
            "event=estimate.model id=\(attempt.uuidString) code=reconstruction source=host",
        ])

        let two = await estimator.run(try input(path: .twoView))
        #expect(two.durations.map(\.stage) == Stage.allCases)
        #expect(Stage.allCases.map(\.rawValue) == ["segment.top", "segment.oblique", "foods", "volume.prepare", "volume.measure", "nutrients", "confidence"])
        let estimate = try estimate(two.outcome)
        #expect(estimate.path == .twoView)
        #expect(estimate.oblique != nil)
        // Both frames look straight down here, so the oblique is 25° from its target.
        #expect(abs(try #require(estimate.tiltDeviationOblique) - 25) < 1e-6)
    }

    // MARK: the stub models

    private let stubSize = PixelSize(width: 480, height: 360)

    @Test func theStubProviderWithTheStandardVolumeStepGivesAStubEstimate() async throws {
        let estimator = Estimator(models: StubModels(), foodDatabase: database, order: .default)
        let estimate = try estimate(await estimator.run(try input(size: stubSize)).outcome)
        #expect(estimate.stub)
        #expect(estimate.models == [RecordedModel(.segmenter, .stub, "stub"), RecordedModel(.reconstruction, .stub, "stub")])
        #expect(estimate.chosenMethod == .own)
        #expect(estimate.foods.map(\.name) == ["White rice"])
        #expect(try #require(estimate.foods.first?.volume) > 100)
        #expect(try #require(estimate.totals.carbohydrate) > 20)
        #expect(estimate.segmenterInputSide == 641)
        #expect(estimate.surface?.source == "reconstruction")
        // A stub meal shows no calibration signal.
        #expect(Signals.of(MealState(estimate: estimate, database: database)).isEmpty)
    }

    @Test func aProviderWithNoReconstructionModelGivesAnEstimateWhereDepthIsUsable() async throws {
        // The sensor sees what the reconstruction stub would: a dome on a flat surface.
        let size = PixelSize(width: 240, height: 180)
        let lens = try input(size: stubSize).top.lens.scaled(to: size)
        let dome = try await StubReconstruction().reconstruct(photo: Data(), lens: lens).depth
        let depth = DepthMap(size: size, lens: lens, millimetres: dome.millimetres.floats, confidence: [UInt8](repeating: 2, count: size.count))

        let estimator = Estimator(models: StubModels(hasReconstruction: false), foodDatabase: database, order: .default)
        let estimate = try estimate(await estimator.run(try input(size: stubSize, depth: depth)).outcome)
        #expect(estimate.chosenMethod == .depth)
        #expect(estimate.models == [RecordedModel(.segmenter, .stub, "stub"), RecordedModel(.depthCompletion, .stub, "stub")])
        #expect(estimate.foods[0].methods.map(\.method) == [.depth, .fused])
        #expect(try #require(estimate.foods[0].mass) > 50)
        #expect(estimate.surface?.source == "depth")

        // With no depth either there is nothing to find a surface in.
        let none = await estimator.run(try input(size: stubSize))
        guard case .refused(.noSurface, _) = none.outcome else {
            Issue.record("not refused for no surface: \(none.outcome)")
            return
        }
    }

    // MARK: the segmenter alone

    /// Rendered photos of one scene, top-down first, and the build with the segmenter and neither
    /// shape model that sees them.
    private struct SegmenterAlone: ModelProvider {
        /// Gives each photo's own classes, in the order the estimator asks for them.
        struct Segmenter: SegmenterModel {
            let identity = ModelIdentity(source: .bundled, version: "seg-1")
            let foodListVersion = FoodList.version
            let inputSide = 480
            let scenes: [SceneRenderer]
            let asked = Recorder<Int>()

            func scores(for input: LetterboxedImage) async throws -> ClassScores {
                let mask = scenes[asked.all.count].mask(size: input.content)
                asked.add(1)
                var scores = [Float16](repeating: 0, count: FoodList.classCount * mask.size.count)
                for (pixel, food) in mask.indices.enumerated() { scores[Int(food) * mask.size.count + pixel] = 10 }
                return ClassScores(classes: FoodList.classCount, size: mask.size, photo: input.photo, scores: scores)
            }
        }

        struct Failing: ReconstructionModel, DepthCompletionModel {
            let identity = ModelIdentity(source: .bundled, version: "shape-1")
            let licence: LicenceRecord? = nil
            let scaleThreshold = 0.5

            func reconstruct(photo: Data, lens: LensParameters) throws -> Reconstruction { throw Unnamed() }
            func complete(photo: Data, lens: LensParameters, depth: DepthMap) throws -> DepthImage { throw Unnamed() }
        }

        let scenes: [SceneRenderer]
        /// The build has both shape models, and each throws.
        var hasFailingShapeModels = false

        func segmenter() throws -> any SegmenterModel { Segmenter(scenes: scenes) }
        func depthCompletion() throws -> (any DepthCompletionModel)? { hasFailingShapeModels ? Failing() : nil }
        func reconstruction() throws -> (any ReconstructionModel)? { hasFailingShapeModels ? Failing() : nil }
    }

    private static let rice = Solid(shape: .hemisphere(radius: 40), food: 0)

    /// The hemisphere of rice from above and, in 2-view, from 25° to the side.
    private func estimated(_ path: CapturePath, depth options: DepthOptions?, shapeModelsFail: Bool = false) async throws -> AttemptRecord {
        var scenes = [SceneRenderer(solids: [Self.rice], camera: .looking(from: 350))]
        if path == .twoView { scenes.append(SceneRenderer(solids: [Self.rice], camera: .looking(from: 350, tilt: 25))) }
        let depth = options.map { scenes[0].depthMap(size: PixelSize(width: 240, height: 180), $0) }
        var input = try input(path: path, size: stubSize, depth: depth)
        input.oblique?.pose = scenes[scenes.count - 1].camera.pose
        let models = SegmenterAlone(scenes: scenes, hasFailingShapeModels: shapeModelsFail)
        return await Estimator(models: models, foodDatabase: try Fixtures.foodDatabase(), order: .default).run(input)
    }

    @Test(arguments: [CapturePath.oneView, .twoView])
    func withDepthAndNeitherShapeModelTheEstimateIsMadeByDepth(path: CapturePath) async throws {
        let estimate = try estimate(try await estimated(path, depth: DepthOptions()).outcome)
        #expect(estimate.path == path)
        #expect(estimate.chosenMethod == .depth)
        // Neither shape model ran, so neither is recorded, nor any method of theirs.
        #expect(estimate.models == [RecordedModel(.segmenter, .bundled, "seg-1")])
        #expect(estimate.foods.map(\.name) == ["White rice"])
        #expect(estimate.foods[0].methods.map(\.method) == [.depth])
        #expect(abs(try #require(estimate.foods[0].volume) / Self.rice.volume - 1) < 0.05)
        #expect(try #require(estimate.totals.carbohydrate) > 20)
        #expect(estimate.surface?.source == "depth")
        #expect(estimate.tier == .high)
        #expect(Signals.of(MealState(estimate: estimate, database: try Fixtures.foodDatabase())) == [.calibrationFull])
    }

    @Test(arguments: [CapturePath.oneView, .twoView])
    func withoutUsableDepthAndNeitherShapeModelTheRefusalIsNoSurface(path: CapturePath) async throws {
        for options in [nil, DepthOptions(lowConfidence: { _, _ in true })] {
            guard case .refused(.noSurface, let partial?) = try await estimated(path, depth: options).outcome else {
                Issue.record("not refused for no surface")
                return
            }
            #expect(partial.models == [RecordedModel(.segmenter, .bundled, "seg-1")])
            #expect(partial.chosenMethod == nil)
        }
    }

    @Test(arguments: [CapturePath.oneView, .twoView])
    func withShapeModelsThatFailTheOutcomeIsThatOfABuildWithoutThem(path: CapturePath) async throws {
        for (depth, due) in [(DepthOptions(), [ModelRole.reconstruction, .depthCompletion]), (nil, [.reconstruction])] {
            let failed = try await estimated(path, depth: depth, shapeModelsFail: true)
            #expect(failed.outcome == (try await estimated(path, depth: depth).outcome))
            let runs = try #require(failed.modelOutputs?.volume?.runs)
            #expect(runs.map(\.role) == due && runs.allSatisfy { $0.result == .failed })
        }
    }

    // MARK: what became of the shape models

    /// A reconstruction whose reliability is no number, which the volume step cannot write down.
    private struct Unwritable: ReconstructionModel {
        let identity = ModelIdentity(source: .bundled, version: "rec-1")
        let scaleThreshold = 0.5

        func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
            var made = try await StubReconstruction().reconstruct(photo: photo, lens: lens)
            made.reliability = .nan
            return made
        }
    }

    private struct UnwritableModels: ModelProvider {
        var rule: RuleSegmenter

        func segmenter() throws -> any SegmenterModel { rule }
        func depthCompletion() throws -> (any DepthCompletionModel)? { nil }
        func reconstruction() throws -> (any ReconstructionModel)? { Unwritable() }
    }

    @Test func aRecordSaysHowEachShapeModelEndedWhateverTheOutcome() async throws {
        let rule = RuleSegmenter(classAt: Self.halves(right: 2))
        let made = await estimator(wait: ModelWait()) {}.run(try input())
        #expect(made.shapeModels?.map(\.result) == [.answered] && made.shapeModels == made.modelOutputs?.volume?.runs)

        // An error in the volume step after the model has answered.
        let failed = await Estimator(models: UnwritableModels(rule: rule), foodDatabase: database, order: .default).run(try input())
        #expect(try failure(failed.outcome).kind == nil && failed.modelOutputs == nil)
        #expect(try failure(failed.outcome).partial?.models.map(\.role) == [.segmenter, .reconstruction])
        #expect(failed.shapeModels?.map(\.role) == [.reconstruction] && failed.shapeModels?.map(\.result) == [.answered])

        // Its cause is what names the failure.
        let runs = [ModelRun(role: .reconstruction, result: .timeout, milliseconds: 30_000)]
        var volume = FixedVolumes(result: measured())
        volume.failure = VolumeFailure(output: VolumeModelOutput(runs: runs), cause: OutOfMemory())
        let named = await self.estimator(volume).run(try input())
        #expect(try failure(named.outcome).kind == "out of memory" && named.shapeModels == runs)

        // One before any shape model was due.
        var failing = rule
        failing.fails = true
        let early = await Estimator(models: RuleModels(rule: failing), foodDatabase: database, order: .default).run(try input())
        #expect(try failure(early.outcome).kind == "segmenter.failed" && early.shapeModels == nil)
    }

    // MARK: observers

    @Test func aThrowingObserverIsLoggedAndDropped() async throws {
        let lines = Recorder<String>()
        let counting = CountingObserver()
        let observers = AttemptObservers([ThrowingObserver(), counting], log: Log(category: "Capture") { level, line in
            if level == .error { lines.add(line) }
        })
        let record = await estimator(FixedVolumes(result: measured())).run(try input())
        await observers.attemptStarted(record.input, context: record.context)
        observers.started("foods", attempt: attempt)
        observers.attemptCancelled(attempt: attempt)
        observers.attemptFinished(record)
        observers.mealRecorded(attempt: attempt)
        // The observer after the one that threw is still told, every time.
        #expect(counting.seen.all == [UUID](repeating: attempt, count: 5))
        #expect(lines.all == [String](repeating: "event=observer.failed id=\(attempt.uuidString)", count: 5))
    }
}
