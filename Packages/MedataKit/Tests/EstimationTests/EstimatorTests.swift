import Foundation
import Platform
import Synchronization
import Testing
@testable import Estimation

/// The estimator (2.8, 3.6, 4.9, 4.10, 5.1, 5.2, 7.1, 7.6, 8.2, 14.5, 15.1, 15.5).
struct EstimatorTests {
    static let size = PixelSize(width: 64, height: 48)
    static let databaseBytes = try! Data(contentsOf: FoodDatabaseTests.fixture)
    static let riceFactor = CalibrationFactor(factor: 1.1, status: .calibrated, deviceVerified: false)

    /// The fixture with white rice calibrated for `depth`.
    static func calibratedBytes() throws -> Data {
        try JSONEncoder().encode(Estimates.calibrating("white_rice", ["depth": riceFactor]))
    }

    static func estimator(
        segmenter: any SegmenterModel = StubSegmenter(inputSide: 64), volume: any VolumeMeasuring, database: Data = databaseBytes,
        log: Log = Log(category: "Test")
    ) throws -> Estimator {
        try Estimator(
            segmenter: segmenter, volume: volume, confidence: StandardConfidence(), foodDatabase: database, order: .default,
            buildStamp: "test", log: log
        )
    }

    struct NotAnEstimate: Error {
        let outcome: EstimateOutcome
    }

    static func estimate(_ outcome: EstimateOutcome) throws -> Estimate {
        guard case .estimate(let estimate) = outcome else { throw NotAnEstimate(outcome: outcome) }
        return estimate
    }

    /// Unknown food over a disc at the centre, background elsewhere.
    static let unknownDisc = Scores.classes(width: 64, height: 48) { x, y in
        let (dx, dy) = (Double(x) - 32, Double(y) - 24)
        return dx * dx + dy * dy < 100 ? Scores.unknown : Scores.background
    }

    // MARK: Memory (14.4)

    /// Whatever the outcome, one line at the end with the least seen, in whole megabytes.
    @Test(arguments: [false, true])
    func theLeastMemorySeenIsLoggedOnceAtTheEnd(fails: Bool) async throws {
        let megabyte = 1 << 20
        let lines = LogLines()
        var volumes = FixedVolumes.measuring([(.depth, 150)])
        if fails { volumes.error = ShapeModelError(role: .reconstruction, failure: .failed) }
        var estimator = try Self.estimator(volume: volumes, log: lines.log)
        estimator.availableMemory = Readings([900 * megabyte, 700 * megabyte + 5], then: 800 * megabyte).next
        _ = await estimator.run(Captures.input())
        let logged = lines.all.filter { $0.hasPrefix("event=estimate.memory") }
        #expect(logged == ["event=estimate.memory id=\(Captures.input().attempt.uuidString) available_mb=700"])
        #expect(lines.all.last == logged.first)
    }

    @Test func nothingIsLoggedWhereTheSystemGivesNoFigure() async throws {
        let lines = LogLines()
        var estimator = try Self.estimator(volume: FixedVolumes.measuring([(.depth, 150)]), log: lines.log)
        estimator.availableMemory = { nil }
        _ = await estimator.run(Captures.input())
        #expect(!lines.all.contains { $0.hasPrefix("event=estimate.memory") })
    }

    /// Gives `values` in order, then `rest`.
    private final class Readings: Sendable {
        private let values: Mutex<[Int]>
        private let rest: Int

        init(_ values: [Int], then rest: Int) {
            self.values = Mutex(values)
            self.rest = rest
        }

        var next: @Sendable () -> Int? {
            { self.values.withLock { $0.isEmpty ? self.rest : $0.removeFirst() } }
        }
    }

    // MARK: Determinism

    @Test func estimateRunTwiceOnOneFixtureGivesByteEqualEncodedOutcomes() async throws {
        let estimator = try Self.estimator(volume: FixedVolumes.measuring([(.depth, 150), (.own, 310)]))
        let input = Captures.input()
        let outputs = try await estimator.runModels(input)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let first = try encoder.encode(estimator.estimate(input, outputs))
        let second = try encoder.encode(estimator.estimate(input, outputs))
        #expect(first == second)
        // From recorded outputs that went through `Codable`, as a bundle's do.
        let replayed = try JSONDecoder().decode(ModelOutputs.self, from: encoder.encode(outputs))
        #expect(try encoder.encode(estimator.estimate(input, replayed)) == first)
        // And from the models again.
        #expect(try encoder.encode(await estimator.run(input).outcome) == first)
    }

    // MARK: Nutrients

    @Test func massIsTheCalibratedVolumeTimesDensityAndEachNutrientFollowsIt() async throws {
        let estimator = try Self.estimator(volume: FixedVolumes.measuring([(.depth, 150), (.own, 310)]), database: Self.calibratedBytes())
        let estimate = try Self.estimate(await estimator.run(Captures.input()).outcome)
        let rice = try #require(estimate.foods.first)
        let food = try #require(estimator.foodDatabase.food("white_rice"))
        let mass = 150 * 1.1 * 0.73
        #expect(estimate.foods.count == 1 && rice.number == 1 && rice.food == "white_rice" && rice.name == "White rice")
        #expect(rice.volume == 150)
        #expect(rice.mass == 150 * 1.1 * food.density.value)
        #expect(Estimates.close(rice.mass, mass))
        #expect(rice.carbohydrate == rice.mass! * (food.carbohydrate.value / 100))
        #expect(Estimates.close(rice.protein, mass * food.protein.value / 100))
        #expect(Estimates.close(rice.fat, mass * food.fat.value / 100))
        #expect(Estimates.close(rice.fibre, mass * food.fibre.value / 100))
        #expect(Estimates.close(rice.energy, mass * food.energy.value / 100))
        // Unrounded, with the density and per-100 g values used and their sources.
        #expect(rice.carbohydrate != rice.carbohydrate?.rounded())
        #expect(rice.composition == Composition(food))
        #expect(rice.composition?.carbohydrate.source == food.carbohydrate.source)
        #expect(rice.others.count == 5 && rice.others.allSatisfy { FoodList.kind(of: $0.classIndex) == .solid })
        #expect(estimate.totals.carbohydrate == rice.carbohydrate && estimate.totals.mass == rice.mass && estimate.totals.fat == rice.fat)
        #expect(estimate.chosen == .depth && estimate.order == .default)
        #expect(estimate.depthCoverage == 0.92 && estimate.depthScaleFactor == 1.04 && estimate.ownScale == 0.48)
        #expect(estimate.ownScaleReliability == 0.7 && estimate.surface == SurfaceFacts(kind: .resting, source: "depth", residual: 1.5))
        #expect(estimate.segmenterInputSide == 64 && estimate.photoSize == Self.size && estimate.buildStamp == "test")
        #expect(estimate.foodListVersion == FoodList.version && estimate.foodDatabaseEdition == "fixture")
        #expect(estimate.topMask?.size == Self.size && estimate.obliqueMask == nil)
        #expect(estimate.tilt == TiltDeviations(top: 0, oblique: nil))
    }

    @Test func anUnknownFoodCaptureGivesOneRowWithVolumeAndNoMassAndIsNotRefused() async throws {
        let estimator = try Self.estimator(segmenter: FixedSegmenter(scores: Self.unknownDisc), volume: FixedVolumes.measuring([(.depth, 80)]))
        let estimate = try Self.estimate(await estimator.run(Captures.input()).outcome)
        let unknown = try #require(estimate.foods.first)
        #expect(estimate.foods.count == 1 && unknown.name == "Unknown food" && unknown.food == nil && unknown.kind == .unknown)
        #expect(unknown.volume == 80)
        #expect(unknown.mass == nil && unknown.carbohydrate == nil && unknown.protein == nil && unknown.fat == nil)
        #expect(unknown.fibre == nil && unknown.energy == nil && unknown.composition == nil && unknown.others.isEmpty)
        #expect(estimate.totals == Totals(carbohydrate: nil, mass: nil, fat: nil))
        // No pixel of a list food: the segmentation factor is 0, taken as 0.01.
        #expect(estimate.confidence?.factors.segmentation == 0)
    }

    @Test func everyMethodTheVolumeStepNamesIsRecordedWhole() async throws {
        let methods: [(MethodName, Double)] = [(.depth, 150), (.fused, 140), (.scaled, 170), (.stereo, 120), (.own, 310), (MethodName("trial"), 90)]
        let estimator = try Self.estimator(volume: FixedVolumes.measuring(methods), database: Self.calibratedBytes())
        let estimate = try Self.estimate(await estimator.run(Captures.input()).outcome)
        let rice = try #require(estimate.foods.first)
        #expect(rice.methods.map(\.method) == methods.map(\.0))
        #expect(rice.methods.map(\.volume) == methods.map(\.1))
        #expect(rice.methods.map(\.factor) == [1.1, 1, 1, 1, 1, 1])
        #expect(rice.methods.map(\.calibration) == [Self.riceFactor, nil, nil, nil, nil, nil])
        // Each method's total from the recorded factors, densities and compositions.
        #expect(estimate.total(by: .depth) == estimate.totals.carbohydrate)
        #expect(Estimates.close(estimate.total(by: MethodName("trial")), 90 * 0.73 * 0.32))
        #expect(Estimates.close(estimate.total(by: .own), 310 * 0.73 * 0.32))
        #expect(estimate.total(by: .card) == nil)
    }

    @Test func aBlendsTotalIsTheWeightedMeanOfItsMethodsCalibratedVolumes() async throws {
        let blend = MethodName("depth+own")
        let order = PathOrder(
            entries: [.blend(blend, weights: [BlendWeight(method: .depth, weight: 0.75), BlendWeight(method: .own, weight: 0.25)])],
            bounds: [:], setByUser: false
        )
        var volumes = FixedVolumes.measuring([(.depth, 100), (.own, 200)], order: order)
        volumes.result.chosen = blend
        let estimator = try Self.estimator(volume: volumes, database: Self.calibratedBytes())
        let estimate = try Self.estimate(await estimator.run(Captures.input()).outcome)
        let rice = try #require(estimate.foods.first)
        #expect(Estimates.close(rice.volume, 125))
        #expect(Estimates.close(rice.mass, (0.75 * 100 * 1.1 + 0.25 * 200) * 0.73))
        #expect(estimate.total(by: blend) == estimate.totals.carbohydrate)
    }

    // MARK: Refusals and failures

    @Test func noFoodIsRefusedBeforeTheVolumeStepWithThePartialEstimate() async throws {
        let background = Scores.classes(width: 64, height: 48) { _, _ in Scores.background }
        let lines = LogLines()
        let estimator = try Self.estimator(segmenter: FixedSegmenter(scores: background), volume: FixedVolumes.measuring([(.depth, 1)]), log: lines.log)
        let record = await estimator.run(Captures.input())
        guard case .refused(.noFood, let partial?) = record.outcome else {
            Issue.record("Not refused for no food: \(record.outcome)")
            return
        }
        #expect(partial.foods.isEmpty && partial.models.map(\.role) == [.segmenter] && partial.topMask != nil)
        #expect(record.outputs?.volume == nil)
        #expect(record.stages.map(\.stage) == [.segmentTop, .foods])
        #expect(lines.all.contains("event=estimate.refused id=\(Captures.input().attempt.uuidString) code=noFood"))
    }

    @Test func aRefusalFromTheVolumeStepCarriesWhatItWorkedOut() async throws {
        var volumes = FixedVolumes.measuring([(.own, 200)])
        volumes.result.chosen = nil
        volumes.result.refusal = .noScale
        volumes.result.methods[0].mayBeChosen = false
        let estimator = try Self.estimator(volume: volumes)
        let record = await estimator.run(Captures.input())
        guard case .refused(.noScale, let partial?) = record.outcome else {
            Issue.record("Not refused for no scale: \(record.outcome)")
            return
        }
        #expect(partial.depthCoverage == 0.92 && partial.surface != nil && partial.chosen == nil)
        let rice = try #require(partial.foods.first)
        #expect(rice.methods.map(\.volume) == [200] && rice.volume == nil && rice.mass == nil && rice.carbohydrate == nil)
        #expect(partial.confidence == nil && partial.tier == nil)
        #expect(record.stages.map(\.stage) == [.segmentTop, .foods, .volumePrepare, .volumeMeasure])
    }

    @Test func aThrowGivesFailedWithItsKind() async throws {
        var volumes = FixedVolumes.measuring([(.depth, 1)])
        volumes.error = ShapeModelError(role: .reconstruction, failure: .timedOut)
        let lines = LogLines()
        let record = await (try Self.estimator(volume: volumes, log: lines.log)).run(Captures.input())
        #expect(record.outcome == .failed(kind: "reconstruction timed out"))
        #expect(record.outputs == nil)
        #expect(lines.all.contains("event=estimate.failed id=\(Captures.input().attempt.uuidString) code=reconstruction_timed_out"))

        let segmenter = FixedSegmenter(scores: Self.unknownDisc, fails: true)
        let unnamed = LogLines()
        let failed = await (try Self.estimator(segmenter: segmenter, volume: volumes, log: unnamed.log)).run(Captures.input())
        #expect(failed.outcome == .failed(kind: nil))
        #expect(unnamed.all.contains("event=estimate.failed id=\(Captures.input().attempt.uuidString)"))

        var unreadable = Captures.input()
        unreadable.top.photo = Data("not a photo".utf8)
        #expect(await (try Self.estimator(volume: volumes)).run(unreadable).outcome == .failed(kind: nil))
        await #expect(throws: PhotoDecoderError.unreadable) { try await (try Self.estimator(volume: volumes)).runModels(unreadable) }
    }

    // MARK: The stub models

    @Test func theStubProviderWithStandardVolumeGivesAStubEstimate() async throws {
        let size = PixelSize(width: 160, height: 120)
        let input = Captures.input(size: size, depth: try await Captures.stubDepth(size))
        let estimator = try Estimator(models: StubModels(), foodDatabase: Self.databaseBytes, order: .default, buildStamp: "test")
        let estimate = try Self.estimate(await estimator.run(input).outcome)
        #expect(estimate.models.map(\.role) == [.segmenter, .reconstruction, .depthCompletion])
        #expect(estimate.models.allSatisfy { $0.identity.source == .stub } && estimate.stub)
        #expect(estimate.chosen == .depth && estimate.foods.map(\.food) == ["white_rice"])
        #expect(estimate.foods[0].methods.map(\.method) == [.depth, .fused, .scaled, .own])
        #expect((estimate.totals.carbohydrate ?? 0) > 0 && estimate.confidence != nil && estimate.tier != nil)
    }

    @Test func aProviderWithNoReconstructionModelGivesAnEstimateWhereDepthIsUsable() async throws {
        let size = PixelSize(width: 160, height: 120)
        let input = Captures.input(size: size, depth: try await Captures.stubDepth(size))
        let estimator = try Estimator(models: StubModels(withReconstruction: false), foodDatabase: Self.databaseBytes, order: .default, buildStamp: "test")
        let estimate = try Self.estimate(await estimator.run(input).outcome)
        #expect(estimate.models.map(\.role) == [.segmenter, .depthCompletion])
        #expect(estimate.chosen == .depth && estimate.foods[0].methods.map(\.method) == [.depth, .fused])
        #expect(estimate.ownScale == nil && estimate.ownScaleReliability == nil)
    }

    // MARK: Stages and records

    @Test func eachStageReportsItsStartAndLogsItsLinesInTheTablesOrder() async throws {
        let lines = LogLines()
        let started = StartedStages()
        let estimator = try Self.estimator(volume: FixedVolumes.measuring([(.depth, 150)]), log: lines.log)
        let input = Captures.input(.twoView)
        let record = await estimator.run(input, stageStarted: started.callback)
        #expect(started.all == Stage.allCases)
        #expect(record.stages.map(\.stage) == Stage.allCases)
        let id = input.attempt.uuidString
        let stageLines = lines.all.filter { $0.hasPrefix("event=stage.") }
        #expect(stageLines.count == 2 * Stage.allCases.count)
        for (index, stage) in Stage.allCases.enumerated() {
            #expect(stageLines[2 * index] == "event=stage.start id=\(id) code=\(stage.rawValue)")
            #expect(stageLines[2 * index + 1] == "event=stage.end id=\(id) code=\(stage.rawValue) ms=\(record.stages[index].milliseconds)")
        }
        let estimate = try Self.estimate(record.outcome)
        #expect(estimate.path == .twoView && estimate.obliqueMask != nil)
        #expect(Estimates.close(estimate.tilt.oblique, 0))
    }

    @Test func theAttemptRecordHoldsTheInputOutputsAndContext() async throws {
        let estimator = try Self.estimator(volume: FixedVolumes.measuring([(.depth, 150)]))
        let input = Captures.input()
        let record = await estimator.run(input)
        #expect(record.input == input && record.outputs?.segmenter == ModelRun(role: .segmenter, identity: StubModels.identity))
        #expect(record.context.foodDatabase == Self.databaseBytes && record.context.foodDatabaseEdition == "fixture")
        #expect(record.context.order == .default && record.context.foodListVersion == FoodList.version && record.context.buildStamp == "test")
        let decoded = try JSONDecoder().decode(AttemptRecord.self, from: JSONEncoder().encode(record))
        #expect(decoded.outcome == record.outcome && decoded.stages == record.stages)
    }

    @Test func aThrowingObserverIsLoggedAndDropped() async throws {
        let record = await (try Self.estimator(volume: FixedVolumes.measuring([(.depth, 150)]))).run(Captures.input())
        let lines = LogLines()
        let told = Told()
        let observers = AttemptObservers([Throwing(), told], log: lines.log)
        observers.attemptFinished(record)
        observers.mealRecorded(attempt: record.input.attempt)
        #expect(told.all == ["finished", "recorded"])
        let id = record.input.attempt.uuidString
        #expect(lines.all == ["event=observer.failed id=\(id) code=attemptFinished", "event=observer.failed id=\(id) code=mealRecorded"])
    }

    @Test func estimationMakesNoNetworkRequest() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/Estimation").standardized
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(files.count > 20)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in ["URLSession", "URLRequest", "NWConnection", "import Network"] {
                #expect(!text.contains(word), "\(file.lastPathComponent) names \(word)")
            }
        }
    }
}

/// An observer that throws on every call.
struct Throwing: AttemptObserver {
    struct Failure: Error {}

    func attemptFinished(_ record: AttemptRecord) throws { throw Failure() }
    func mealRecorded(attempt: UUID) throws { throw Failure() }
}

/// An observer that keeps what it was told.
final class Told: AttemptObserver {
    private let recorded = Mutex<[String]>([])

    func attemptFinished(_ record: AttemptRecord) throws { recorded.withLock { $0.append("finished") } }
    func mealRecorded(attempt: UUID) throws { recorded.withLock { $0.append("recorded") } }

    var all: [String] {
        recorded.withLock { $0 }
    }
}
