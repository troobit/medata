import Platform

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

/// Which of the pipeline's models made an output (15.1).
public enum ModelRole: String, Sendable, Codable {
    case segmenter, reconstruction
    case depthCompletion = "depth_completion"
}

/// One model run, as the meal records it: its role, source and version (15.1).
public struct ModelRun: Sendable, Codable, Equatable {
    public var role: ModelRole
    public var identity: ModelIdentity

    public init(role: ModelRole, identity: ModelIdentity) {
        self.role = role
        self.identity = identity
    }
}

/// The models the pipeline runs. A build may carry no reconstruction model; that is not a failure.
public protocol ModelProvider: Sendable {
    var segmenter: any SegmenterModel { get }
    var depthCompletion: any DepthCompletionModel { get }
    var reconstruction: (any ReconstructionModel)? { get }
    /// The licence records the models carry, for About (platform 8.4).
    var licences: [LicenceRecord] { get }
}

extension ModelProvider {
    /// None: a stub derives from nothing.
    public var licences: [LicenceRecord] { [] }
}
