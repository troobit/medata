import Foundation
import Platform

/// A stage of the pipeline, in the order the stages run (estimation design, Pipeline stages). Its
/// raw value is the log line's code.
public enum Stage: String, Sendable, Codable, CaseIterable {
    case segmentTop = "segment.top"
    case segmentOblique = "segment.oblique"
    case foods
    case volumePrepare = "volume.prepare"
    case volumeMeasure = "volume.measure"
    case nutrients
    case confidence
}

/// How long a stage took.
public struct StageDuration: Sendable, Codable, Equatable {
    public var stage: Stage
    public var milliseconds: Int

    public init(stage: Stage, milliseconds: Int) {
        self.stage = stage
        self.milliseconds = milliseconds
    }
}

/// What the stages that run a model gave, recorded so that `Estimator.estimate` replays from them
/// with no model (training 8.1, 8.2). The `foods` stage runs with the models, because the volume
/// step's models need its masks.
public struct ModelOutputs: Sendable, Codable {
    public var segmenter: ModelRun
    public var segmenterInputSide: Int
    public var top: ClassScores
    public var oblique: ClassScores?
    public var foods: FoundFoods
    /// The other foods of 3.8, by food number.
    public var others: [Int: [OtherFood]]
    /// Nil where the `foods` stage refused, so the volume step's models did not run.
    public var volume: VolumeModelOutput?

    public init(
        segmenter: ModelRun, segmenterInputSide: Int, top: ClassScores, oblique: ClassScores?, foods: FoundFoods,
        others: [Int: [OtherFood]], volume: VolumeModelOutput?
    ) {
        self.segmenter = segmenter
        self.segmenterInputSide = segmenterInputSide
        self.top = top
        self.oblique = oblique
        self.foods = foods
        self.others = others
        self.volume = volume
    }
}

/// One attempt as training's recorder and replay take it (estimation design, Recording a meal,
/// Observers).
public struct AttemptRecord: Sendable, Codable {
    public var input: CaptureInput
    /// Nil where a model stage threw.
    public var outputs: ModelOutputs?
    public var outcome: EstimateOutcome
    /// Each stage that ran, in order.
    public var stages: [StageDuration]
    public var context: AttemptContext
    /// The remote request's record, where one was sent (12.9); set once the request has ended.
    public var remote: RemoteRecord?
}

/// The build's data an attempt was estimated with.
public struct AttemptContext: Sendable, Codable {
    /// The food database's bytes as bundled.
    public var foodDatabase: Data
    public var foodDatabaseEdition: String
    /// The build's estimate order; the path's order as used is the estimate's.
    public var order: EstimateOrder
    public var foodListVersion: String
    public var buildStamp: String
}

/// Turns a capture into an estimate (estimation design, Data flow of one capture). `runModels` runs
/// the models and gives values that are recorded; `estimate` is a pure, synchronous function of the
/// capture input, those values and the build's data. No stage reads `UserDefaults`, developer mode
/// or a clock except to time itself, and nothing here makes a network request.
public struct Estimator: Sendable {
    public typealias StageStarted = @Sendable (Stage) -> Void

    public let foodDatabase: FoodDatabase
    let foodDatabaseBytes: Data
    private(set) var segmenter: any SegmenterModel
    private(set) var volume: any VolumeMeasuring
    let confidence: any ConfidenceScoring
    let order: EstimateOrder
    let buildStamp: String
    let log: Log
    /// The memory left to the app, which `run` watches.
    var availableMemory = MemoryWatch.available

    /// The pipeline with `StandardVolume` over the provider's shape models. Throws where the food
    /// database's food list is not `FoodList`.
    public init(
        models: any ModelProvider, foodDatabase: Data, order: EstimateOrder, buildStamp: String = BuildInfo.stamp,
        log: Log = Log(category: "Capture")
    ) throws {
        try self.init(
            segmenter: models.segmenter,
            volume: StandardVolume(reconstruction: models.reconstruction, depthCompletion: models.depthCompletion, order: order, log: log),
            confidence: StandardConfidence(), foodDatabase: foodDatabase, order: order, buildStamp: buildStamp, log: log
        )
    }

    init(
        segmenter: any SegmenterModel, volume: any VolumeMeasuring, confidence: any ConfidenceScoring, foodDatabase: Data,
        order: EstimateOrder, buildStamp: String, log: Log
    ) throws {
        self.foodDatabase = try FoodDatabase.load(foodDatabase)
        foodDatabaseBytes = foodDatabase
        self.segmenter = segmenter
        self.volume = volume
        self.confidence = confidence
        self.order = order
        self.buildStamp = buildStamp
        self.log = log
    }

    /// The same pipeline with `StandardVolume` over other models, for one capture: the app gives
    /// the model host's this way (15.3).
    public func using(_ models: any ModelProvider) -> Estimator {
        var estimator = self
        estimator.segmenter = models.segmenter
        estimator.volume = StandardVolume(
            reconstruction: models.reconstruction, depthCompletion: models.depthCompletion, order: order, log: log
        )
        return estimator
    }

    // MARK: Entry points

    /// `runModels` then `estimate`, with each stage's duration. A throw is the outcome `failed`. Logs
    /// the least memory left to the app once at its end, whatever the outcome (14.4).
    public func run(_ input: CaptureInput, stageStarted: @escaping StageStarted = { _ in }) async -> AttemptRecord {
        let memory = MemoryWatch(availableMemory)
        defer {
            if let least = memory.finish() { log.info("estimate.memory", .id(input.attempt), .named("available_mb", .count(least >> 20))) }
        }
        var stages = StageTimer(attempt: input.attempt, log: log, started: stageStarted)
        var outputs: ModelOutputs?
        let outcome: EstimateOutcome
        do {
            let made = try await runModels(input, stages: &stages)
            outputs = made
            outcome = estimate(input, made, stages: &stages)
        } catch {
            outcome = failed(error, attempt: input.attempt)
        }
        let context = AttemptContext(
            foodDatabase: foodDatabaseBytes, foodDatabaseEdition: foodDatabase.edition, order: order,
            foodListVersion: FoodList.version, buildStamp: buildStamp
        )
        return AttemptRecord(input: input, outputs: outputs, outcome: outcome, stages: stages.durations, context: context)
    }

    /// The stages that run a model: `segment.top`, `segment.oblique` in 2-view, `foods` and, unless
    /// it refused, `volume.prepare`.
    public func runModels(_ input: CaptureInput, stageStarted: @escaping StageStarted = { _ in }) async throws -> ModelOutputs {
        var stages = StageTimer(attempt: input.attempt, log: log, started: stageStarted)
        do {
            return try await runModels(input, stages: &stages)
        } catch {
            _ = failed(error, attempt: input.attempt)
            throw error
        }
    }

    /// The pure stages: `volume.measure`, `nutrients` and `confidence`. The same input and outputs
    /// always give the same outcome.
    public func estimate(_ input: CaptureInput, _ outputs: ModelOutputs, stageStarted: @escaping StageStarted = { _ in }) -> EstimateOutcome {
        var stages = StageTimer(attempt: input.attempt, log: log, started: stageStarted)
        return estimate(input, outputs, stages: &stages)
    }

    // MARK: Model stages

    private func runModels(_ input: CaptureInput, stages: inout StageTimer) async throws -> ModelOutputs {
        let top = try await stages.time(.segmentTop) { try await segment(input.top.photo) }
        var oblique: ClassScores?
        if let frame = input.oblique {
            oblique = try await stages.time(.segmentOblique) { try await segment(frame.photo) }
        }
        let (found, others) = stages.time(.foods) {
            let found = FoodFinder.find(top: top, oblique: oblique)
            var others: [Int: [OtherFood]] = [:]
            for food in found.foods where FoodList.kind(of: food.classIndex) != nil {
                others[food.number] = OtherFoods.ranked(food: food.classIndex, mask: found.top, scores: top, log: log)
            }
            return (found, others)
        }
        var outputs = ModelOutputs(
            segmenter: ModelRun(role: .segmenter, identity: segmenter.identity), segmenterInputSide: segmenter.inputSide, top: top,
            oblique: oblique, foods: found, others: others, volume: nil
        )
        logSource(outputs.segmenter, attempt: input.attempt)
        guard found.refusal == nil else { return outputs }
        let request = Self.volumeRequest(input, found)
        let prepared = try await stages.time(.volumePrepare) { try await volume.prepare(request) }
        for model in prepared.models { logSource(model, attempt: input.attempt) }
        outputs.volume = prepared
        return outputs
    }

    /// Whether a model run was the build's, a stub or the model host's (15.1).
    private func logSource(_ model: ModelRun, attempt: UUID) {
        log.info("model.source", .id(attempt), .code(model.role.rawValue), .named("source", .code(model.identity.source.rawValue)))
    }

    private func segment(_ photo: Data) async throws -> ClassScores {
        let image = Letterbox.make(try PhotoDecoder.decode(photo), side: segmenter.inputSide)
        return try await segmenter.scores(for: image)
    }

    static func volumeRequest(_ input: CaptureInput, _ found: FoundFoods) -> VolumeRequest {
        let view = { (frame: CapturedFrame, mask: FoodMask) in
            ViewInput(
                photo: frame.photo, size: frame.size, lens: frame.lens, pose: frame.pose, depth: frame.depth, mask: mask,
                sessionGeneration: frame.sessionGeneration
            )
        }
        var oblique: ViewInput?
        if let frame = input.oblique, let mask = found.oblique {
            oblique = view(frame, mask)
        }
        return VolumeRequest(
            path: input.path, top: view(input.top, found.top), oblique: oblique,
            foods: found.foods.map { VolumeFood(number: $0.number, classIndex: $0.classIndex) }, card: input.card,
            hasDepthSensor: input.settings.hasDepthSensor, userOrder: input.settings.userOrder
        )
    }

    // MARK: Pure stages

    private func estimate(_ input: CaptureInput, _ outputs: ModelOutputs, stages: inout StageTimer) -> EstimateOutcome {
        var estimate = Estimate(
            path: input.path, photoSize: input.top.size, tilt: TiltDeviations(top: input.top.pose, oblique: input.oblique?.pose),
            models: [outputs.segmenter] + (outputs.volume?.models ?? []), foodListVersion: FoodList.version,
            foodDatabaseEdition: foodDatabase.edition, buildStamp: buildStamp
        )
        estimate.segmenterInputSide = outputs.segmenterInputSide
        estimate.unsupportedLiquid = outputs.foods.unsupportedLiquidSeen
        estimate.topMask = outputs.foods.top
        estimate.obliqueMask = outputs.foods.oblique
        guard let models = outputs.volume else {
            return refused(outputs.foods.refusal ?? .noFood, partial: estimate, attempt: input.attempt)
        }

        let request = Self.volumeRequest(input, outputs.foods)
        let result = stages.time(.volumeMeasure) { volume.measure(request, models) }
        estimate.chosen = result.chosen
        estimate.order = result.order
        estimate.stereoPoints = result.stereoPoints
        estimate.depthScaleFactor = result.depthScaleFactor
        estimate.ownScale = result.ownScale
        estimate.ownScaleReliability = result.ownScaleReliability
        estimate.surface = result.surface
        estimate.depthCoverage = result.depthCoverage
        estimate.scaleAtSurface = result.scaleAtSurface
        let rows = {
            outputs.foods.foods.map { food in
                EstimatedFood(
                    number: food.number, classIndex: food.classIndex, food: foodDatabase.food(classIndex: food.classIndex), result: result,
                    others: outputs.others[food.number] ?? []
                )
            }
        }
        guard let chosen = result.chosen else {
            // What the volume step worked out before refusing: each food's volume by every method.
            estimate.foods = rows()
            return refused(result.refusal ?? .noVolume, partial: estimate, attempt: input.attempt)
        }

        stages.time(.nutrients) {
            estimate.foods = rows()
            estimate.totals = MealState(estimate: estimate, database: foodDatabase).totals
        }
        stages.time(.confidence) {
            let factors = confidence.factors(path: input.path, scores: outputs.top, mask: outputs.foods.top, volume: result, tilt: estimate.tilt)
            let value = Confidence.combine(segmentation: factors.segmentation, geometry: factors.geometry).value
            estimate.confidence = Confidence(value: value, factors: factors)
            (estimate.tier, estimate.tierBound) = Confidence.tier(
                chosen: chosen, order: result.order, carbohydrate: estimate.totals.carbohydrate, value: value
            )
        }
        return .estimate(estimate)
    }

    // MARK: Outcomes

    private func refused(_ reason: RefusalReason, partial: Estimate, attempt: UUID) -> EstimateOutcome {
        log.info("estimate.refused", .id(attempt), .code(reason.rawValue))
        return .refused(reason, partial: partial)
    }

    /// A thrown error as an outcome, by its kind where it has one (7.2). A cancelled estimate was
    /// abandoned (2.7), not failed, and is not logged.
    private func failed(_ error: any Error, attempt: UUID) -> EstimateOutcome {
        let kind = (error as? any EstimateError)?.kind
        if !(error is CancellationError) {
            if let kind {
                log.info("estimate.failed", .id(attempt), .code(kind.replacingOccurrences(of: " ", with: "_")))
            } else {
                log.info("estimate.failed", .id(attempt))
            }
        }
        return .failed(kind: kind)
    }
}

/// Reports each stage's start, logs its start and end lines (2.8), and keeps its duration.
struct StageTimer {
    let attempt: UUID
    let log: Log
    let started: Estimator.StageStarted
    private(set) var durations: [StageDuration] = []

    init(attempt: UUID, log: Log, started: @escaping Estimator.StageStarted) {
        self.attempt = attempt
        self.log = log
        self.started = started
    }

    mutating func time<Output>(_ stage: Stage, _ body: () throws -> Output) rethrows -> Output {
        let start = begin(stage)
        defer { end(stage, since: start) }
        return try body()
    }

    mutating func time<Output>(_ stage: Stage, _ body: () async throws -> Output) async rethrows -> Output {
        let start = begin(stage)
        defer { end(stage, since: start) }
        return try await body()
    }

    private func begin(_ stage: Stage) -> ContinuousClock.Instant {
        started(stage)
        log.info("stage.start", .id(attempt), .code(stage.rawValue))
        return ContinuousClock.now
    }

    private mutating func end(_ stage: Stage, since start: ContinuousClock.Instant) {
        let milliseconds = Int((ContinuousClock.now - start) / .milliseconds(1))
        durations.append(StageDuration(stage: stage, milliseconds: milliseconds))
        log.info("stage.end", .id(attempt), .code(stage.rawValue), .ms(milliseconds))
    }
}
