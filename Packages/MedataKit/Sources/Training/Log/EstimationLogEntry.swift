import Estimation
import Foundation

/// How an attempt ended, on the phone alone (12.2).
public enum AttemptResult: String, Sendable, Codable {
    case estimate, refusal, error

    init(_ outcome: EstimateOutcome) {
        self = switch outcome {
        case .estimate: .estimate
        case .refused: .refusal
        case .failed: .error
        }
    }
}

/// What became of an attempt's capture bundle (9.2, 11.6, 12.2).
public enum BundleState: String, Sendable, Codable {
    case pending, written, off, skipped, failed
}

/// What the log keeps of an attempt's remote request (12.3).
public struct RemoteSummary: Sendable, Codable, Equatable {
    public var tag: String
    public var modelIdentifier: String
    public var outcome: RemoteOutcome
    public var latencyMs: Int
    /// As the provider reports it; nothing where it reports none.
    public var cost: Double?
    /// The phone refused or failed, and the answer became the estimate (estimation 12.8).
    public var suppliedEstimate: Bool

    public init(tag: String, modelIdentifier: String, outcome: RemoteOutcome, latencyMs: Int, cost: Double?, suppliedEstimate: Bool) {
        self.tag = tag
        self.modelIdentifier = modelIdentifier
        self.outcome = outcome
        self.latencyMs = latencyMs
        self.cost = cost
        self.suppliedEstimate = suppliedEstimate
    }

    /// Nothing where the attempt sent no request. A valid answer after a refusal or an error
    /// always becomes the estimate, and `answered` is only ever a valid one.
    public init?(_ attempt: AttemptRecord) {
        guard let remote = attempt.remote else { return nil }
        let hasEstimate = if case .estimate = attempt.outcome { true } else { false }
        self.init(
            tag: remote.tag, modelIdentifier: remote.modelIdentifier, outcome: remote.outcome, latencyMs: remote.durationMs, cost: nil,
            suppliedEstimate: !hasEstimate && remote.outcome == .answered
        )
    }
}

/// One attempt as the estimation log keeps it (training design, Estimation-log entry). It holds no
/// image (12.4), and every figure is the on-device estimate's own, whatever a remote model or the
/// user then changed. The phone and replay on the Mac make it the same way (8.1).
public struct EstimationLogEntry: Sendable, Codable, Equatable {
    public struct Food: Sendable, Codable, Equatable {
        public var number: Int
        /// The food-list key; nothing for `Unknown food`.
        public var food: String?
        public var name: String
        /// In grams, by the chosen method.
        public var mass: Double?
        public var carbohydrate: Double?
        /// By the name of each method worked out.
        public var methods: [String: Volume]
    }

    /// One food's volume by one method, in cm³ before and after calibration; nothing where the
    /// method gives the food none.
    public struct Volume: Sendable, Codable, Equatable {
        public var measured: Double?
        public var calibrated: Double?
        public var factor: Double
    }

    /// The identity of its meal too, where `recorded`.
    public var attempt: UUID
    /// When the top-down photo was taken.
    public var time: Date
    public var recorded: Bool
    public var result: AttemptResult
    public var refusal: RefusalReason?
    public var error: String?
    /// The total in grams; nothing after a refusal or an error.
    public var carbohydrate: Double?
    public var path: CapturePath
    public var chosenMethod: String?
    /// The methods and blends that were worked out and could be chosen (14.3).
    public var choosableMethods: [String]
    public var foods: [Food]
    public var confidence: Double?
    public var tier: Tier?
    public var tierBound: Double?
    public var factors: [ConfidenceFactor]
    /// In degrees, from each photo's target.
    public var tiltDeviationTop: Double
    public var tiltDeviationOblique: Double?
    public var surface: SurfaceFacts?
    public var depthCoverage: Double?
    public var depthScaleFactor: Double?
    public var ownScale: Double?
    public var ownScaleReliability: Double?
    public var stereoPoints: Int?
    public var durations: [StageDuration]
    /// How each shape model that was due ended, and how long it was waited for; nothing where none was.
    public var shapeModels: [ModelRun]?
    /// The least memory left to the app while the estimate ran; nothing after an interrupted attempt,
    /// in a replay on the Mac and where the system gives no figure (12.8).
    public var leastMemoryBytes: Int?
    public var models: [RecordedModel]
    public var foodListVersion: String
    public var foodDatabaseEdition: String
    public var buildStamp: String
    public var bundle: BundleState
    public var remote: RemoteSummary?

    /// After a refusal the entry holds what had been worked out; after an error, what is known of
    /// the capture and the build.
    public init(attempt record: AttemptRecord, remote: RemoteSummary?, bundle: BundleState) {
        let estimate: Estimate?
        switch record.outcome {
        case .estimate(let made):
            estimate = made
        case .refused(let reason, let partial):
            (refusal, estimate) = (reason, partial)
        case .failed(let kind, _):
            (error, estimate) = (kind, nil)
        }
        result = AttemptResult(record.outcome)
        attempt = record.input.attempt
        time = record.input.top.takenAt
        recorded = false
        carbohydrate = result == .estimate ? estimate?.totals.carbohydrate : nil
        path = record.input.path
        chosenMethod = estimate?.chosenMethod?.rawValue
        choosableMethods = record.choosable.map(\.rawValue)
        let calibrated = estimate?.calibrated
        foods = (estimate?.foods ?? []).map { food in
            var volumes: [String: Volume] = [:]
            for row in food.methods {
                let after = calibrated?.volume(number: food.number, method: row.method) { _ in row.factor }
                volumes[row.method.rawValue] = Volume(measured: row.volume, calibrated: after, factor: row.factor)
            }
            return Food(number: food.number, food: food.food, name: food.name, mass: food.mass, carbohydrate: food.carbohydrate, methods: volumes)
        }
        confidence = estimate?.confidence
        tier = estimate?.tier
        tierBound = estimate?.tierBound
        factors = estimate?.factors ?? []
        let capture = CaptureFacts(record.input)
        tiltDeviationTop = estimate?.tiltDeviationTop ?? capture.tiltDeviationTop
        tiltDeviationOblique = estimate?.tiltDeviationOblique ?? capture.tiltDeviationOblique
        surface = estimate?.surface
        depthCoverage = estimate?.depthCoverage
        depthScaleFactor = estimate?.depthScaleFactor
        ownScale = estimate?.ownScale
        ownScaleReliability = estimate?.ownScaleReliability
        stereoPoints = estimate?.stereoPoints
        durations = record.durations
        shapeModels = record.shapeModels.flatMap { $0.isEmpty ? nil : $0 }
        leastMemoryBytes = record.leastMemory
        models = record.models
        foodListVersion = record.context.foodListVersion
        foodDatabaseEdition = record.context.foodDatabaseEdition
        buildStamp = record.context.buildStamp
        self.bundle = bundle
        self.remote = remote
    }

    /// Whether no model was a stub or a Mac's: only such an attempt counts in a figure of the phone's Benchmark (1.5, 14.3).
    public var modelsBundled: Bool {
        models.allSatisfy { $0.identity.source == .bundled }
    }
}

extension AttemptRecord {
    /// Every model the attempt ran. None is known where a model stage failed.
    var models: [RecordedModel] {
        modelOutputs.map { [RecordedModel(role: .segmenter, identity: $0.segmenter)] + ($0.volume?.models ?? []) } ?? []
    }
}

extension AttemptOutcome {
    public init(_ entry: EstimationLogEntry) {
        self.init(path: entry.path, modelsBundled: entry.modelsBundled, result: entry.result, choosable: entry.choosableMethods)
    }
}
