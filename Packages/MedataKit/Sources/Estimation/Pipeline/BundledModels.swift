import CoreML
import Foundation

/// The models the build carries, from its compiled model files (estimation design, Model sources).
/// The load checks read each file's description and no weights; a model's weights load at its first
/// prediction. The segmenter is made once and kept, because the live view runs it too. Each shape
/// model is made at each call and let go when its caller is done with it, and its weights with it, so
/// no two are held at once (14.4). A build with no reconstruction file has no reconstruction model,
/// which is not a failure.
public struct BundledModels: ModelProvider {
    /// Makes the model of a compiled file, to be loaded with the configuration its wrapper sets.
    public typealias Load = @Sendable (URL, MLModelConfiguration) throws -> any CoreMLModel

    private let checkedSegmenter: Result<CoreMLSegmenter, any Error>
    private let reconstructionFile: URL?
    private let depthCompletionFile: URL?
    private let load: Load

    /// `foodDatabaseFoodList` is the food list the build's food database was made for; the
    /// segmenter must be for the same one.
    public init(
        segmenter: URL?, reconstruction: URL?, depthCompletion: URL?, foodDatabaseFoodList: String?,
        load: @escaping Load = BundledModels.loadFile
    ) {
        checkedSegmenter = Result {
            guard let segmenter else { throw ModelRefusal(role: .segmenter, reason: .missing) }
            return try CoreMLSegmenter(load(segmenter, CoreMLSegmenter.configuration), foodDatabaseFoodList: foodDatabaseFoodList)
        }
        reconstructionFile = reconstruction
        depthCompletionFile = depthCompletion
        self.load = load
    }

    /// The files Xcode compiles `Segmenter.mlpackage`, `Reconstruction.mlpackage` and
    /// `DepthCompletion.mlpackage` into, in `bundle`.
    public init(bundle: Bundle, foodDatabaseFoodList: String?) {
        func file(_ name: String) -> URL? { bundle.url(forResource: name, withExtension: "mlmodelc") }
        self.init(
            segmenter: file("Segmenter"), reconstruction: file("Reconstruction"), depthCompletion: file("DepthCompletion"),
            foodDatabaseFoodList: foodDatabaseFoodList
        )
    }

    /// Reads what a compiled model file declares; Core ML loads its weights at the first prediction.
    public static let loadFile: Load = { try FileModel(contentsOf: $0, configuration: $1) }

    public func segmenter() throws -> any SegmenterModel {
        try checkedSegmenter.get()
    }

    public func depthCompletion() throws -> any DepthCompletionModel {
        guard let depthCompletionFile else { throw ModelRefusal(role: .depthCompletion, reason: .missing) }
        return try CoreMLDepthCompletion(load(depthCompletionFile, CoreMLDepthCompletion.configuration))
    }

    public func reconstruction() throws -> (any ReconstructionModel)? {
        guard let reconstructionFile else { return nil }
        return try CoreMLReconstruction(load(reconstructionFile, CoreMLReconstruction.configuration))
    }
}
