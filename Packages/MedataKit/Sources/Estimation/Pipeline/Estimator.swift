import Foundation
import Platform

/// The stages of an estimate, in the order they run. The raw value is the log line's `code` (2.8).
public enum Stage: String, Sendable, Codable, CaseIterable {
    case segmentTop = "segment.top"
    case segmentOblique = "segment.oblique"
    case foods
    case volumePrepare = "volume.prepare"
    case volumeMeasure = "volume.measure"
    case nutrients
    case confidence
}

public struct StageDuration: Sendable, Codable, Equatable {
    public var stage: Stage
    public var milliseconds: Int
}

/// What the stages that run a model gave, recorded. With the capture input it is everything
/// `Estimator.estimate` reads besides the build's data files.
public struct ModelOutputs: Sendable, Codable, Equatable {
    public var segmenter: ModelIdentity
    public var segmenterInputSide: Int
    public var top: ClassScores
    public var oblique: ClassScores?
    /// The `foods` stage's result: the masks, the detected foods and any `noFood` refusal.
    public var foods: FoundFoods
    /// The other foods of 3.8 for each detected food, in the foods' order.
    public var otherFoods: [[OtherFood]]
    /// The volume step's recorded output; nothing where the capture was refused before it.
    public var volume: VolumeModelOutput?

    public init(
        segmenter: ModelIdentity, segmenterInputSide: Int, top: ClassScores, oblique: ClassScores?, foods: FoundFoods,
        otherFoods: [[OtherFood]], volume: VolumeModelOutput?
    ) {
        self.segmenter = segmenter
        self.segmenterInputSide = segmenterInputSide
        self.top = top
        self.oblique = oblique
        self.foods = foods
        self.otherFoods = otherFoods
        self.volume = volume
    }
}

/// One attempt, whole: what training's recorder and replay take.
public struct AttemptRecord: Sendable {
    public var input: CaptureInput
    /// Nothing where a model stage threw.
    public var modelOutputs: ModelOutputs?
    public var outcome: EstimateOutcome
    /// Millimetres per top-down pixel at the resting surface, for the remote request (12.2).
    public var scaleAtSurface: Double?
    /// The record of the attempt's remote request, where one was sent (12.9).
    public var remote: RemoteRecord?
    /// Each stage that ran, in order, with how long it took.
    public var durations: [StageDuration]
    public var context: AttemptContext
    /// The methods, and the blends of the order, that could have been chosen (4.17), for training 14.3.
    public var choosable: [MethodName] = []
    /// What became of each shape model that was due, whatever the outcome. Nothing where the
    /// attempt ended before one was, or the volume step's output does not say.
    public var shapeModels: [ModelRun]?
    /// The least memory the app had left while the estimate ran, in bytes, set by who measured it.
    /// Nothing where the system gives no figure (training 12.8).
    public var leastMemory: Int?
}

extension AttemptRecord {
    /// An attempt the app's end cut short, of which the input alone is left (training 11.10).
    /// `stage` is the one that had started last, where it is known.
    public init(interrupted input: CaptureInput, stage: String? = nil, context: AttemptContext) {
        self.init(
            input: input, outcome: .failed(kind: (["interrupted"] + [stage].compactMap(\.self)).joined(separator: "."), partial: nil),
            durations: [], context: context
        )
    }
}

/// The build's data an estimate was made with.
public struct AttemptContext: Sendable, Equatable {
    /// The food database in its file form, and its edition.
    public var foodDatabase: Data
    public var foodDatabaseEdition: String
    /// The estimate order the build ships.
    public var order: EstimateOrder
    public var foodListVersion: String
    public var buildStamp: String

    public init(foodDatabase: Data, foodDatabaseEdition: String, order: EstimateOrder, foodListVersion: String, buildStamp: String) {
        self.foodDatabase = foodDatabase
        self.foodDatabaseEdition = foodDatabaseEdition
        self.order = order
        self.foodListVersion = foodListVersion
        self.buildStamp = buildStamp
    }
}

/// The on-device pipeline (estimation design, Pipeline stages). `runModels` runs the stages that
/// run a model; `estimate` is a pure, synchronous function of the capture input, the recorded
/// model outputs and the build's data, so the same capture always gives the same estimate (4.9).
/// No stage reads a setting, developer mode or a clock, except to time itself for the log.
public struct Estimator: Sendable {
    private let models: any ModelProvider
    private let database: FoodDatabase
    private let order: EstimateOrder
    private let volume: any VolumeMeasuring
    private let wait: ModelWait
    private let confidence: any ConfidenceScoring
    /// What the next attempt is made with.
    public let context: AttemptContext
    private let now: @Sendable () -> ContinuousClock.Instant
    private let log: Log

    /// With the standard volume step. Both wait for their models by `wait`.
    public init(models: any ModelProvider, foodDatabase: FoodDatabase, order: EstimateOrder, wait: ModelWait = ModelWait()) {
        self.init(
            models: models, foodDatabase: foodDatabase, order: order, volume: StandardVolume(models: models, order: order, wait: wait), wait: wait
        )
    }

    /// `wait` holds the limit of the segmenter's runs, and `now` is the clock the stages are timed by.
    public init(
        models: any ModelProvider, foodDatabase: FoodDatabase, order: EstimateOrder, volume: any VolumeMeasuring,
        confidence: any ConfidenceScoring = StandardConfidence(), buildStamp: String = BuildInfo.stamp,
        wait: ModelWait = ModelWait(), now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }, log: Log = Log(category: "Capture")
    ) {
        self.models = models
        database = foodDatabase
        self.order = order
        self.volume = volume
        self.confidence = confidence
        self.wait = wait
        self.now = now
        self.log = log
        context = AttemptContext(
            foodDatabase: (try? foodDatabase.encoded()) ?? Data(), foodDatabaseEdition: foodDatabase.edition, order: order,
            foodListVersion: FoodList.version, buildStamp: buildStamp
        )
    }

    /// Runs both halves and gives the attempt's record. A throw becomes the outcome `failed`.
    /// `onStage` is told of each stage as it starts.
    public func run(_ input: CaptureInput, onStage: (@Sendable (Stage) -> Void)? = nil) async -> AttemptRecord {
        var timer = StageTimer(attempt: input.attempt, now: now, log: log, onStage: onStage)
        var outputs: ModelOutputs?
        var scale: Double?
        var choosable: [MethodName] = []
        let shapeModels: [ModelRun]?
        let outcome: EstimateOutcome
        do {
            let made = try await runModels(input, timer: &timer)
            outputs = made
            shapeModels = made.volume?.runs
            outcome = estimate(input, made, timer: &timer, scaleAtSurface: &scale, choosable: &choosable)
        } catch {
            let failure = error as? VolumeFailure
            let cause = failure?.cause ?? error
            shapeModels = failure?.output.runs
            outcome = .failed(kind: (cause as? any EstimateError)?.kind, partial: partial(input, after: cause, models: failure?.output.models ?? []))
        }
        // Where each model's output came from (15.1).
        for model in outputs.map({ [RecordedModel(role: .segmenter, identity: $0.segmenter)] + ($0.volume?.models ?? []) }) ?? [] {
            log.info("estimate.model", .id(input.attempt), .code(model.role.rawValue), .named("source", .code(model.identity.source.rawValue)))
        }
        switch outcome {
        case .estimate: break
        case .refused(let reason, _): log.info("estimate.refused", .id(input.attempt), .code(reason.rawValue))
        case .failed(let kind, _): log.error("estimate.failed", .id(input.attempt), .code(kind ?? "none"))
        }
        return AttemptRecord(
            input: input, modelOutputs: outputs, outcome: outcome, scaleAtSurface: scale, durations: timer.durations, context: context,
            choosable: choosable, shapeModels: shapeModels
        )
    }

    public func runModels(_ input: CaptureInput, onStage: (@Sendable (Stage) -> Void)? = nil) async throws -> ModelOutputs {
        var timer = StageTimer(attempt: input.attempt, now: now, log: log, onStage: onStage)
        return try await runModels(input, timer: &timer)
    }

    public func estimate(_ input: CaptureInput, _ outputs: ModelOutputs) -> EstimateOutcome {
        var timer = StageTimer(attempt: input.attempt, now: now, log: log, onStage: nil)
        var scale: Double?
        var choosable: [MethodName] = []
        return estimate(input, outputs, timer: &timer, scaleAtSurface: &scale, choosable: &choosable)
    }

    // MARK: the stages that run a model

    private func runModels(_ input: CaptureInput, timer: inout StageTimer) async throws -> ModelOutputs {
        let segmenter: any SegmenterModel
        do {
            segmenter = try models.segmenter()
        } catch {
            throw ShapeModelError(role: .segmenter, cause: .failed)
        }
        let top = try await segment(input.top, with: segmenter, as: .segmentTop, timer: &timer)
        var oblique: ClassScores?
        if let frame = input.oblique {
            oblique = try await segment(frame, with: segmenter, as: .segmentOblique, timer: &timer)
        }

        var start = timer.begin(.foods)
        let found = FoodFinder.find(top: top, oblique: oblique)
        let others = found.foods.map { OtherFoods.ranked(for: $0, in: found.top, scores: top, log: log) }
        timer.end(.foods, since: start)

        var prepared: VolumeModelOutput?
        if found.refusal == nil {
            start = timer.begin(.volumePrepare)
            defer { timer.end(.volumePrepare, since: start) }
            prepared = try await volume.prepare(Self.request(input, found))
        }
        return ModelOutputs(
            segmenter: segmenter.identity, segmenterInputSide: segmenter.inputSide, top: top, oblique: oblique, foods: found,
            otherFoods: others, volume: prepared
        )
    }

    private func segment(_ frame: CapturedFrame, with segmenter: any SegmenterModel, as stage: Stage, timer: inout StageTimer) async throws -> ClassScores {
        let start = timer.begin(stage)
        defer { timer.end(stage, since: start) }
        let photo = try PhotoDecoder.decode(frame.photo)
        let input = Letterbox.make(photo, side: segmenter.inputSide)
        return try await wait.output(of: .segmenter, within: wait.nextLimit()) { try await segmenter.scores(for: input) }
    }

    private static func request(_ input: CaptureInput, _ found: FoundFoods) -> VolumeRequest {
        var oblique: ViewInput?
        if let frame = input.oblique, let mask = found.oblique {
            oblique = ViewInput(frame, mask: mask)
        }
        return VolumeRequest(
            path: input.path, top: ViewInput(input.top, mask: found.top), oblique: oblique, foods: found.foods.map(VolumeFood.init),
            card: input.card, hasDepthSensor: input.settings.hasDepthSensor, userOrder: input.settings.estimateOrder
        )
    }

    // MARK: the pure stages

    private func estimate(
        _ input: CaptureInput, _ outputs: ModelOutputs, timer: inout StageTimer, scaleAtSurface: inout Double?, choosable: inout [MethodName]
    ) -> EstimateOutcome {
        let found = outputs.foods
        let capture = CaptureFacts(input)
        let models = [RecordedModel(role: .segmenter, identity: outputs.segmenter)] + (outputs.volume?.models ?? [])
        var estimate = blank(input, models: models, inputSide: outputs.segmenterInputSide, found, capture)
        if let reason = found.refusal {
            return .refused(reason, partial: estimate)
        }

        var start = timer.begin(.volumeMeasure)
        let result = volume.measure(Self.request(input, found), outputs.volume ?? VolumeModelOutput())
        timer.end(.volumeMeasure, since: start)
        scaleAtSurface = result.scaleAtSurface
        choosable = result.order.choosable(among: result.methods)
        estimate.order = result.order
        estimate.surface = result.surface
        estimate.depthCoverage = result.depthCoverage
        estimate.depthScaleFactor = result.depthScaleFactor
        estimate.ownScale = result.ownScale
        estimate.ownScaleReliability = result.ownScaleReliability
        estimate.stereoPoints = result.stereoPoints
        if let reason = result.refusal {
            // What every method measured is kept; with no chosen method there is no mass.
            estimate.foods = rows(found, outputs.otherFoods, result)
            return .refused(reason, partial: estimate)
        }

        start = timer.begin(.nutrients)
        estimate.chosenMethod = result.chosen
        estimate.foods = rows(found, outputs.otherFoods, result)
        // The estimate and a corrected meal are summed by one function (5.7, 5.8).
        estimate.totals = MealState(estimate: estimate, database: database).totals
        timer.end(.nutrients, since: start)

        start = timer.begin(.confidence)
        let factors = confidence.factors(scores: outputs.top, top: found.top, oblique: found.oblique, volume: result, capture: capture)
        let segmentation = factors.first { $0.name == ConfidenceFactor.segmentation }?.value ?? 0
        let geometry = factors.filter { $0.name != ConfidenceFactor.segmentation }.reduce(1) { $0 * $1.value }
        let combined = Confidence.combine(segmentation: segmentation, geometry: geometry)
        estimate.factors = factors
        estimate.segmentationFactor = segmentation
        estimate.geometryFactor = geometry
        estimate.confidence = combined.value
        // From the measured bound for the path and the chosen entry, where the build ships one
        // and there is a total for it to multiply; otherwise from the value (6.3).
        if let bound = result.chosen.flatMap(result.order.bound(forChosen:)), let total = estimate.totals.carbohydrate {
            estimate.tier = .of(bound: bound, total: total)
            estimate.tierBound = bound
        } else {
            estimate.tier = combined.tier
        }
        timer.end(.confidence, since: start)
        return .estimate(estimate)
    }

    /// The estimate before anything is measured: what is known of the capture and its models.
    private func blank(
        _ input: CaptureInput, models: [RecordedModel], inputSide: Int, _ found: FoundFoods, _ capture: CaptureFacts
    ) -> Estimate {
        Estimate(
            path: input.path, foods: [], chosenMethod: nil,
            order: order.path(input.path, userOrder: input.settings.estimateOrder), totals: Totals(), confidence: nil, tier: nil,
            tierBound: nil, segmentationFactor: nil, geometryFactor: nil, factors: [], tiltDeviationTop: capture.tiltDeviationTop,
            tiltDeviationOblique: capture.tiltDeviationOblique, surface: nil, depthCoverage: nil, depthScaleFactor: nil, ownScale: nil,
            ownScaleReliability: nil, stereoPoints: nil, degraded: nil, unsupportedLiquid: found.unsupportedLiquidSeen,
            stub: models.contains { $0.identity.source == .stub }, models: models, foodListVersion: context.foodListVersion,
            foodDatabaseEdition: context.foodDatabaseEdition, buildStamp: context.buildStamp,
            segmenterInputSide: inputSide, photoSize: input.top.size, top: found.top, oblique: found.oblique
        )
    }

    /// What is known of a capture whose estimate threw, for a remote answer to complete (12.8): no
    /// food is found, in masks of the segmenter's size. `shapeModels` are those that answered. Nothing where a photo cannot be read.
    private func partial(_ input: CaptureInput, after error: any Error, models shapeModels: [RecordedModel]) -> Estimate? {
        guard !(error is PhotoDecoder.Failure), let segmenter = try? models.segmenter() else { return nil }
        func background(_ frame: CapturedFrame) -> FoodMask {
            let size = Letterbox.content(of: frame.size, side: segmenter.inputSide)
            return FoodMask(size: size, photo: frame.size, classes: [UInt8](repeating: UInt8(FoodList.background), count: size.count))
        }
        let found = FoundFoods(
            top: background(input.top), oblique: input.oblique.map(background), foods: [], unsupportedLiquidSeen: false, refusal: nil,
            mergedAwayTop: [], mergedAwayOblique: []
        )
        let segmenterFailed = (error as? ShapeModelError)?.role == .segmenter
        return blank(
            input, models: segmenterFailed ? [] : [RecordedModel(role: .segmenter, identity: segmenter.identity)] + shapeModels,
            inputSide: segmenter.inputSide, found, CaptureFacts(input)
        )
    }

    /// One row per detected food: its volume by every method worked out with the factor used,
    /// and by the chosen method its mass (calibrated volume × density) and each nutrient
    /// (mass × value per 100 g ÷ 100), unrounded. `Unknown food` has volume only (3.6).
    private func rows(_ found: FoundFoods, _ others: [[OtherFood]], _ result: VolumeResult) -> [EstimatedFood] {
        let calibrated = Calibrated(result)
        return found.foods.enumerated().map { position, detected in
            let food = database.food(at: detected.index)
            let number = detected.number
            let mass = food.flatMap { food in
                result.chosen.flatMap { calibrated.volume(food: food, number: number, method: $0) }.map { $0 * food.density.value }
            }
            func nutrient(_ value: Sourced<Double>?) -> Double? {
                value.flatMap { value in mass.map { $0 * value.value / 100 } }
            }
            return EstimatedFood(
                number: number, origin: .device, food: food?.id, name: food?.name ?? FoodList.unknownFoodName,
                kind: VolumeFood(detected).kind, volume: result.chosen.flatMap { calibrated.volume(food: nil, number: number, method: $0) },
                mass: mass, carbohydrate: nutrient(food?.carbohydrate), protein: nutrient(food?.protein), fat: nutrient(food?.fat),
                fibre: nutrient(food?.fibre), energy: nutrient(food?.energy), composition: food.map(Composition.init),
                note: result.foodNotes[number],
                methods: result.methods.map { measured in
                    let factor = food?.kind == .solid ? food?.calibration[measured.method.rawValue] : nil
                    return FoodMethod(
                        method: measured.method, volume: measured.volumes[number],
                        factor: Calibrated.factor(food: food, method: measured.method), status: factor?.status,
                        deviceVerified: factor?.deviceVerified
                    )
                },
                others: others.indices.contains(position) ? others[position] : []
            )
        }
    }
}

/// Tells of each stage as it starts, logs its start and end, and keeps its duration (2.8).
private struct StageTimer {
    let attempt: UUID
    let now: @Sendable () -> ContinuousClock.Instant
    let log: Log
    let onStage: (@Sendable (Stage) -> Void)?
    var durations: [StageDuration] = []

    func begin(_ stage: Stage) -> ContinuousClock.Instant {
        onStage?(stage)
        log.info("stage.start", .id(attempt), .code(stage.rawValue))
        return now()
    }

    mutating func end(_ stage: Stage, since start: ContinuousClock.Instant) {
        let milliseconds = Int((now() - start) / .milliseconds(1))
        log.info("stage.end", .id(attempt), .code(stage.rawValue), .ms(milliseconds))
        durations.append(StageDuration(stage: stage, milliseconds: milliseconds))
    }
}

extension PhotoDecoder.Failure: EstimateError {
    public var kind: String { "photo.unreadable" }
}
