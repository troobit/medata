/// Where a model's output came from (15.1).
public enum ModelSource: String, Sendable, Codable {
    case bundled, stub, host
}

/// A model's source and version, recorded with its output (15.1).
public struct ModelIdentity: Sendable, Codable, Equatable {
    public var source: ModelSource
    public var version: String

    public init(source: ModelSource, version: String) {
        self.source = source
        self.version = version
    }
}

/// The three models an estimate may run, as the meal records them.
public enum ModelRole: String, Sendable, Codable {
    case segmenter, reconstruction
    case depthCompletion = "depth_completion"
}

/// A model an estimate ran, by its role, as the meal records it (15.1).
public struct RecordedModel: Sendable, Codable, Equatable {
    public var role: ModelRole
    public var identity: ModelIdentity

    public init(role: ModelRole, identity: ModelIdentity) {
        self.role = role
        self.identity = identity
    }

    public init(_ role: ModelRole, _ source: ModelSource, _ version: String) {
        self.init(role: role, identity: ModelIdentity(source: source, version: version))
    }
}

/// Gives the pipeline its three models. Each call gives a model that passed its load checks, whose
/// weights may load at its first prediction; a throw is a model that failed them. A build may lack
/// either shape model, which is none and not a failure: its methods are then not worked out (4.10).
public protocol ModelProvider: Sendable {
    func segmenter() throws -> any SegmenterModel
    func depthCompletion() throws -> (any DepthCompletionModel)?
    func reconstruction() throws -> (any ReconstructionModel)?
}

extension ModelProvider {
    /// The models there are, as a meal and a bundle record them. One that fails its load checks is left out.
    public var identities: [RecordedModel] {
        let models: [(ModelRole, ModelIdentity?)] = [
            (.segmenter, try? segmenter().identity), (.reconstruction, try? reconstruction()?.identity),
            (.depthCompletion, try? depthCompletion()?.identity),
        ]
        return models.compactMap { role, identity in identity.map { RecordedModel(role: role, identity: $0) } }
    }
}

/// The stub models. Always compiled, so the package's tests use them; the app's provider gives
/// them under `MODEL_STUB` (platform 4.2).
public struct StubModels: ModelProvider {
    private let hasReconstruction: Bool
    private let hasDepthCompletion: Bool

    public init(hasReconstruction: Bool = true, hasDepthCompletion: Bool = true) {
        self.hasReconstruction = hasReconstruction
        self.hasDepthCompletion = hasDepthCompletion
    }

    public func segmenter() -> any SegmenterModel { StubSegmenter() }
    public func depthCompletion() -> (any DepthCompletionModel)? { hasDepthCompletion ? StubDepthCompletion() : nil }
    public func reconstruction() -> (any ReconstructionModel)? { hasReconstruction ? StubReconstruction() : nil }
}

extension ModelIdentity {
    static let stub = ModelIdentity(source: .stub, version: "stub")
}

/// The disc the stub models agree on: at the image's centre, with a radius of 20 % of its width.
struct StubDisc {
    let centreX: Double
    let centreY: Double
    let radius: Double

    init(in size: PixelSize) {
        centreX = Double(size.width) / 2
        centreY = Double(size.height) / 2
        radius = Double(size.width) * 0.2
    }

    /// The distance of a pixel's centre from the disc's, as a share of the radius.
    func reach(x: Int, y: Int) -> Double {
        let (dx, dy) = (Double(x) + 0.5 - centreX, Double(y) + 0.5 - centreY)
        return (dx * dx + dy * dy).squareRoot() / radius
    }
}
