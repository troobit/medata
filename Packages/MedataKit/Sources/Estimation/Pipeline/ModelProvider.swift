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

/// The models the pipeline runs. A build may carry no reconstruction model; that is not a failure.
public protocol ModelProvider: Sendable {
    var segmenter: any SegmenterModel { get }
    var depthCompletion: any DepthCompletionModel { get }
    var reconstruction: (any ReconstructionModel)? { get }
}
