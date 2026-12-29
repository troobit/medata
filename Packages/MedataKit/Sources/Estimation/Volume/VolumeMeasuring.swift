import Foundation

/// The volume step, as the pipeline knows it (estimation design, The volume step).
public protocol VolumeMeasuring: Sendable {
    /// Runs any model the step needs. Its result is recorded and passed back unchanged.
    func prepare(_ request: VolumeRequest) async throws -> VolumeModelOutput
    /// Pure and synchronous: the same request and model output always give the same result.
    func measure(_ request: VolumeRequest, _ models: VolumeModelOutput) -> VolumeResult
}

public struct VolumeRequest: Sendable, Codable, Equatable {
    public var path: CapturePath
    public var top: ViewInput
    public var oblique: ViewInput?
    public var foods: [VolumeFood]
    public var card: CardCorners?
    public var hasDepthSensor: Bool
    /// The user's estimate order, where set (13.12).
    public var userOrder: [MethodName]?

    public init(
        path: CapturePath, top: ViewInput, oblique: ViewInput? = nil, foods: [VolumeFood], card: CardCorners? = nil,
        hasDepthSensor: Bool, userOrder: [MethodName]? = nil
    ) {
        self.path = path
        self.top = top
        self.oblique = oblique
        self.foods = foods
        self.card = card
        self.hasDepthSensor = hasDepthSensor
        self.userOrder = userOrder
    }
}

/// One photo as the volume step reads it, with the mask `FoodFinder` made for it.
public struct ViewInput: Sendable, Codable, Equatable {
    public var photo: Data
    public var size: PixelSize
    public var lens: LensParameters
    public var pose: CameraPose
    public var depth: DepthMap?
    public var mask: FoodMask
    /// The frame's; two photos pair only when theirs match.
    public var sessionGeneration: Int

    public init(
        photo: Data, size: PixelSize, lens: LensParameters, pose: CameraPose, depth: DepthMap?, mask: FoodMask, sessionGeneration: Int = 0
    ) {
        self.photo = photo
        self.size = size
        self.lens = lens
        self.pose = pose
        self.depth = depth
        self.mask = mask
        self.sessionGeneration = sessionGeneration
    }

    public init(_ frame: CapturedFrame, mask: FoodMask) {
        self.init(
            photo: frame.photo, size: frame.size, lens: frame.lens, pose: frame.pose, depth: frame.depth, mask: mask,
            sessionGeneration: frame.sessionGeneration
        )
    }
}

/// A detected food as the volume step reads it.
public struct VolumeFood: Sendable, Codable, Equatable {
    public enum Kind: String, Sendable, Codable {
        case solid, liquid, unknown
    }

    public var number: Int
    /// The food's class in the masks: its food-list index, or `Unknown food`'s.
    public var index: Int
    public var kind: Kind

    public init(number: Int, index: Int, kind: Kind) {
        self.number = number
        self.index = index
        self.kind = kind
    }

    public init(_ food: DetectedFood) {
        let kind: Kind = switch food.kind {
        case .solid: .solid
        case .liquid: .liquid
        case nil: .unknown
        }
        self.init(number: food.number, index: food.index, kind: kind)
    }
}

/// What became of a shape model that was due in an estimate, and how long it was waited for (7.7, 14.7).
public struct ModelRun: Sendable, Codable, Equatable {
    public enum Result: String, Sendable, Codable {
        case answered, failed, timeout
        /// Not started, because another still ran (14.8).
        case busy
    }

    public var role: ModelRole
    public var result: Result
    public var milliseconds: Int

    public init(role: ModelRole, result: Result, milliseconds: Int) {
        self.role = role
        self.result = result
        self.milliseconds = milliseconds
    }
}

public struct VolumeModelOutput: Sendable, Codable, Equatable {
    /// Each model that answered, with its source and version.
    public var models: [RecordedModel]
    /// Named, and opaque to the pipeline.
    public var blobs: [String: Data]
    /// Each shape model the build carries that was due, in the order they were. Nothing in an output that does not say.
    public var runs: [ModelRun]?

    public init(models: [RecordedModel] = [], blobs: [String: Data] = [:], runs: [ModelRun]? = nil) {
        self.models = models
        self.blobs = blobs
        self.runs = runs
    }
}

/// An error in the volume step, with what the shape models had given by then.
public struct VolumeFailure: Error {
    public var output: VolumeModelOutput
    public var cause: any Error

    public init(output: VolumeModelOutput, cause: any Error) {
        self.output = output
        self.cause = cause
    }
}

public struct MethodVolumes: Sendable, Codable, Equatable {
    public var method: MethodName
    /// Food number → measured cm³, before any calibration factor. A food the method gives no volume is absent.
    public var volumes: [Int: Double]
    public var mayBeChosen: Bool

    public init(method: MethodName, volumes: [Int: Double], mayBeChosen: Bool) {
        self.method = method
        self.volumes = volumes
        self.mayBeChosen = mayBeChosen
    }
}

public struct VolumeResult: Sendable, Codable, Equatable {
    /// Every method worked out, any number, in a fixed order.
    public var methods: [MethodVolumes]
    /// Nil exactly when `refusal` is set.
    public var chosen: MethodName?
    /// The path's estimate order as the step read it, with any blend's weights.
    public var order: PathOrder
    public var refusal: RefusalReason?
    public var surface: SurfaceFacts?
    /// The share of the food area with a depth reading.
    public var depthCoverage: Double?
    /// The factor of 4.12.
    public var depthScaleFactor: Double?
    public var ownScale: Double?
    public var ownScaleReliability: Double?
    /// Millimetres per top-down pixel at the resting surface, for 12.2.
    public var scaleAtSurface: Double?
    /// Points placed from two photos (4.21); nil in 1-view.
    public var stereoPoints: Int?
    public var foodNotes: [Int: FoodNote]
    /// Pairs of adjacent cells of different foods more than 10 mm apart, by the chosen method (6.2).
    public var heightSteps: Int

    public init(
        methods: [MethodVolumes] = [], chosen: MethodName? = nil, order: PathOrder, refusal: RefusalReason? = nil,
        surface: SurfaceFacts? = nil, depthCoverage: Double? = nil, depthScaleFactor: Double? = nil, ownScale: Double? = nil,
        ownScaleReliability: Double? = nil, scaleAtSurface: Double? = nil, stereoPoints: Int? = nil,
        foodNotes: [Int: FoodNote] = [:], heightSteps: Int = 0
    ) {
        self.methods = methods
        self.chosen = chosen
        self.order = order
        self.refusal = refusal
        self.surface = surface
        self.depthCoverage = depthCoverage
        self.depthScaleFactor = depthScaleFactor
        self.ownScale = ownScale
        self.ownScaleReliability = ownScaleReliability
        self.scaleAtSurface = scaleAtSurface
        self.stereoPoints = stereoPoints
        self.foodNotes = foodNotes
        self.heightSteps = heightSteps
    }
}

public struct SurfaceFacts: Sendable, Codable, Equatable {
    public var kind: SurfaceKind
    /// `depth` or `reconstruction`.
    public var source: String
    /// In mm: the root mean square point-to-surface distance. Absent when not fitted to points.
    public var residual: Double?

    public init(kind: SurfaceKind, source: String, residual: Double?) {
        self.kind = kind
        self.source = source
        self.residual = residual
    }
}

/// Whether volume is measured from the surface the food rests on, or from the one surrounding it (4.3).
public enum SurfaceKind: String, Sendable, Codable {
    case resting, surrounding
}

public enum FoodNote: String, Sendable, Codable {
    case topDownOnly, liquidLeftOut, liquidMeasured
}
