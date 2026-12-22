import Foundation

// The volume step's seam (estimation design, The volume step). The pipeline knows only these types;
// how volumes are measured is behind `VolumeMeasuring`, whose one conformance is `StandardVolume`.

/// Measures every detected food's volume in every way the capture allows (4.1 to 4.23).
public protocol VolumeMeasuring: Sendable {
    /// Runs any model the step needs. Its result is recorded and passed back unchanged.
    func prepare(_ request: VolumeRequest) async throws -> VolumeModelOutput
    /// Pure and synchronous: the same request and model output always give the same result.
    func measure(_ request: VolumeRequest, _ models: VolumeModelOutput) -> VolumeResult
}

/// Everything the volume step reads of a capture.
public struct VolumeRequest: Sendable, Codable, Equatable {
    public var path: CapturePath
    public var top: ViewInput
    public var oblique: ViewInput?
    public var foods: [VolumeFood]
    /// The top-down card's corners, 2-view only (4.16).
    public var card: CardCorners?
    public var hasDepthSensor: Bool
    /// The user's estimate order, where they have set one (13.12).
    public var userOrder: [MethodName]?

    public init(
        path: CapturePath, top: ViewInput, oblique: ViewInput?, foods: [VolumeFood], card: CardCorners?,
        hasDepthSensor: Bool, userOrder: [MethodName]?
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

/// One photo of the capture as the volume step reads it, in the one convention of `Geometry.swift`.
public struct ViewInput: Sendable, Codable, Equatable {
    public var photo: Data
    public var size: PixelSize
    public var lens: LensParameters
    public var pose: CameraPose
    public var depth: DepthMap?
    /// The detected foods' mask for this photo (3.9).
    public var mask: FoodMask
    /// The AR session's generation when the photo was taken: two photos are placed against each
    /// other only when theirs match (4.21).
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
}

/// A detected food as the volume step needs it: its row number and its class in the masks.
public struct VolumeFood: Sendable, Codable, Equatable {
    public enum Kind: String, Sendable, Codable {
        case solid, liquid, unknown
    }

    public var number: Int
    /// The food-list index its pixels hold in the masks.
    public var classIndex: Int
    public var kind: Kind

    public init(number: Int, classIndex: Int, kind: Kind) {
        self.number = number
        self.classIndex = classIndex
        self.kind = kind
    }

    /// A food whose kind is the food list's for its class, and `unknown` for `Unknown food`.
    public init(number: Int, classIndex: Int) {
        let kind: Kind = switch FoodList.kind(of: classIndex) {
        case .solid: .solid
        case .liquid: .liquid
        case nil: .unknown
        }
        self.init(number: number, classIndex: classIndex, kind: kind)
    }
}

/// What `prepare` ran: each model's role, source and version, and named outputs the pipeline records and
/// passes back without reading.
public struct VolumeModelOutput: Sendable, Codable, Equatable {
    public var models: [ModelRun]
    public var blobs: [String: Data]

    public init(models: [ModelRun], blobs: [String: Data]) {
        self.models = models
        self.blobs = blobs
    }
}

/// One method's volumes for a capture.
public struct MethodVolumes: Sendable, Codable, Equatable {
    public var method: MethodName
    /// Food number → measured cm³, before any calibration factor. A food the method gives no volume,
    /// or a volume of zero, is absent.
    public var volumes: [Int: Double]
    public var mayBeChosen: Bool

    public init(method: MethodName, volumes: [Int: Double], mayBeChosen: Bool) {
        self.method = method
        self.volumes = volumes
        self.mayBeChosen = mayBeChosen
    }
}

/// The volume step's result. A refusal carries whatever facts were worked out before it.
public struct VolumeResult: Sendable, Codable, Equatable {
    /// Every method worked out, in the order the step works them out.
    public var methods: [MethodVolumes]
    /// Nil exactly when `refusal` is set.
    public var chosen: MethodName?
    /// The path's estimate order as the step read it, with any blend's weights.
    public var order: PathOrder
    public var refusal: RefusalReason?
    public var surface: SurfaceFacts?
    /// The share of the food area with a depth reading (4.11).
    public var depthCoverage: Double?
    /// The factor of 4.12.
    public var depthScaleFactor: Double?
    /// The reconstruction's own scale, as millimetres per top-down pixel at its plane under the food
    /// area's centroid (4.14).
    public var ownScale: Double?
    public var ownScaleReliability: Double?
    /// Millimetres per top-down pixel at the chosen method's plane under the food area's centroid (12.2).
    public var scaleAtSurface: Double?
    /// Points placed from two photos (4.21); nil in 1-view.
    public var stereoPoints: Int?
    public var foodNotes: [Int: FoodNote]
    /// Pairs of edge-adjacent cells of different foods more than 10 mm apart in the chosen method's
    /// grid (6.2).
    public var heightSteps: Int

    public init(
        methods: [MethodVolumes], chosen: MethodName?, order: PathOrder, refusal: RefusalReason?, surface: SurfaceFacts?,
        depthCoverage: Double?, depthScaleFactor: Double?, ownScale: Double?, ownScaleReliability: Double?,
        scaleAtSurface: Double?, stereoPoints: Int?, foodNotes: [Int: FoodNote], heightSteps: Int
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

/// What the resting surface is, where it was found and how well it was fitted. A stand-in surface
/// cannot pass as a fitted one.
public struct SurfaceFacts: Sendable, Codable, Equatable {
    public var kind: SurfaceKind
    /// `depth` or `reconstruction`.
    public var source: String
    /// Millimetres: the root mean square point-to-surface distance; absent when not fitted to points.
    public var residual: Double?

    public init(kind: SurfaceKind, source: String, residual: Double?) {
        self.kind = kind
        self.source = source
        self.residual = residual
    }
}

/// The plate, board or tray the food rests on, or the surface around the food where that could not
/// be identified (4.3).
public enum SurfaceKind: String, Sendable, Codable {
    case resting, surrounding
}

public enum FoodNote: String, Sendable, Codable {
    /// Seen in the top-down photo only (4.6).
    case topDownOnly
    /// A liquid absent from the chosen method's volumes (4.7).
    case liquidLeftOut
    /// A liquid measured by the chosen method (4.7).
    case liquidMeasured
}
