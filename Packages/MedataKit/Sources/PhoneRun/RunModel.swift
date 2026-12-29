import CoreML
import Estimation
import Foundation
import Synchronization

/// The model of a run, behind the wrapper the app runs it through.
struct RunModel {
    /// The capture has no depth for a depth-completion model.
    struct NoDepth: Error, CustomStringConvertible {
        let description = "the capture has no depth"
    }

    let identity: ModelIdentity
    /// What it runs on, `app` resolved.
    let units: Units
    /// Loads the weights.
    let load: @Sendable () async throws -> Void
    let predict: @Sendable (CapturedFrame) async throws -> RunOutput
    /// The time of the last prediction, without the wrapper's work on the photo and the output.
    var predictionTime: Duration { timed.last }
    private let timed: TimedModel

    /// Throws where the model fails the wrapper's load checks. `units` takes the place of those the app gives the model.
    init(_ file: URL, as role: ModelRole, units: Units, load: BundledModels.Load) throws {
        let configuration = switch role {
        case .segmenter: CoreMLSegmenter.configuration
        case .reconstruction: CoreMLReconstruction.configuration
        case .depthCompletion: CoreMLDepthCompletion.configuration
        }
        if let units = units.coreML { configuration.computeUnits = units }
        self.units = Units(configuration.computeUnits)
        let model = TimedModel(model: try load(file, configuration))
        timed = model
        self.load = { try await model.load() }
        switch role {
        case .segmenter:
            let segmenter = try CoreMLSegmenter(model)
            identity = segmenter.identity
            predict = { photo in
                .scores(try await segmenter.scores(for: Letterbox.make(PhotoDecoder.decode(photo.photo), side: segmenter.inputSide)))
            }
        case .reconstruction:
            let reconstruction = try CoreMLReconstruction(model)
            identity = reconstruction.identity
            predict = { .depth(try await reconstruction.reconstruct(photo: $0.photo, lens: $0.lens).depth) }
        case .depthCompletion:
            let completion = try CoreMLDepthCompletion(model)
            identity = completion.identity
            predict = { photo in
                guard let depth = photo.depth else { throw NoDepth() }
                return .depth(try await completion.complete(photo: photo.photo, lens: photo.lens, depth: depth))
            }
        }
    }
}

/// A model that keeps the time its last prediction took.
private final class TimedModel: CoreMLModel {
    private let model: any CoreMLModel
    private let time = Mutex(Duration.zero)

    init(model: any CoreMLModel) {
        self.model = model
    }

    var declared: DeclaredModel { model.declared }
    var last: Duration { time.withLock { $0 } }

    func load() async throws {
        try await model.load()
    }

    func prediction(from input: any MLFeatureProvider) async throws -> any MLFeatureProvider {
        let start = ContinuousClock.now
        defer { time.withLock { $0 = ContinuousClock.now - start } }
        return try await model.prediction(from: input)
    }
}

/// What a model gave: the segmenter's scores, or a shape model's distances.
public enum RunOutput: Sendable, Equatable {
    case scores(ClassScores)
    case depth(DepthImage)

    struct Malformed: Error {}

    /// In the bundle's tensor format: `scores`, or `millimetres`.
    func encoded() throws -> Data {
        let tensor: TensorFile.Tensor = switch self {
        case .scores(let scores): .init("scores", shape: [scores.classes, scores.size.height, scores.size.width], float16: scores.values)
        case .depth(let image): .init("millimetres", shape: [image.size.height, image.size.width], float32: image.distances)
        }
        return try TensorFile([tensor]).encoded()
    }

    /// Reads `output.tensors`. The sizes that are not in it are the photo's.
    public init(contentsOf file: URL, photo: CapturedFrame) throws {
        guard let tensor = try TensorFile(Data(contentsOf: file)).tensors.first else { throw Malformed() }
        switch (tensor.name, tensor.shape.count) {
        case ("scores", 3):
            guard let scores = tensor.halves else { throw Malformed() }
            self = .scores(ClassScores(
                classes: tensor.shape[0], size: PixelSize(width: tensor.shape[2], height: tensor.shape[1]), photo: photo.size, scores: scores
            ))
        case ("millimetres", 2):
            guard let distances = tensor.floats else { throw Malformed() }
            let size = PixelSize(width: tensor.shape[1], height: tensor.shape[0])
            self = .depth(DepthImage(size: size, lens: photo.lens.scaled(to: size), millimetres: distances))
        default: throw Malformed()
        }
    }
}
