import Estimation
import Foundation
import Platform

/// One served model as the answer's `models` part names it (training 17.2).
struct ServedModel: Decodable {
    /// The output it gave: `reconstruction`, `completion` or `segmentation`.
    var role: String
    var name: String
    var version: String
    /// The reconstruction's reliability, from 0 to 1.
    var reliability: Double?
    /// The reconstruction's own threshold, from 0 to 1 (training 16.6).
    var scaleThreshold: Double?
}

extension HostModels {
    /// The models an answer gives. The answer is multipart: a `models` part, a JSON array of served
    /// models, and one tensor file per output, in a part named by its output (`reconstruction`,
    /// `completion`, `segmentation`). A depth output is a tensor `depth` of height by width in metres
    /// at the model's output size; the segmentation is a tensor `scores` of classes by height by
    /// width, cropped to the photo's part of its square. Each output the capture uses (the
    /// reconstruction; the completion where depth was captured; the segmentation in 1-view) that the
    /// answer lacks, or gives invalid, is logged and the bundled model stands.
    init(_ answer: Multipart, input: CaptureInput, bundled: any ModelProvider, log: Log) {
        guard let served = answer.part("models").flatMap({ try? JSONDecoder().decode([ServedModel].self, from: $0.body) }) else {
            log.error("host.failed", .code("unparsable"))
            self.init(bundled)
            return
        }
        func output<Model>(
            _ name: String, _ tensor: String, _ make: (ServedModel, Tensor) -> Model?
        ) -> Model? {
            let reason: String
            if let model = served.first(where: { $0.role == name }), let part = answer.part(name) {
                if !model.name.isEmpty, !model.version.isEmpty, let found = TensorFile.read(part.body)?.first(where: { $0.name == tensor }),
                   let made = make(model, found) {
                    return made
                }
                reason = "invalid"
            } else {
                reason = "missing"
            }
            log.error("host.failed", .code(reason), .named("role", .code(name)))
            return nil
        }

        let lens = input.top.lens
        let reconstruction = output("reconstruction", "depth") { Self.reconstruction($0, $1, lens: lens) } ?? bundled.reconstruction
        var completion = bundled.depthCompletion
        if input.top.depth != nil, let served = output("completion", "depth", { Self.completion($0, $1, lens: lens) }) {
            completion = served
        }
        var segmenter = bundled.segmenter
        if input.oblique == nil, let served = output("segmentation", "scores", { Self.segmenter($0, $1, photo: input.top.size) }) {
            segmenter = served
        }
        self.init(segmenter: segmenter, depthCompletion: completion, reconstruction: reconstruction)
    }

    private static func identity(_ model: ServedModel) -> ModelIdentity {
        ModelIdentity(source: .host, version: "\(model.name)@\(model.version)")
    }

    /// A depth tensor in metres as a depth image in millimetres, with the photo's lens scaled to its
    /// size. A distance not above zero, or not finite, is none.
    private static func depthImage(_ tensor: Tensor, lens: LensParameters) -> DepthImage? {
        guard tensor.shape.count == 2, tensor.shape.allSatisfy({ $0 > 0 }), let metres = tensor.floats else { return nil }
        let size = PixelSize(width: tensor.shape[1], height: tensor.shape[0])
        let millimetres = metres.map { $0 > 0 && $0.isFinite ? $0 * Float(millimetresPerMetre) : .nan }
        return DepthImage(size: size, lens: lens.scaled(to: size), millimetres: millimetres)
    }

    private static func reconstruction(_ model: ServedModel, _ tensor: Tensor, lens: LensParameters) -> (any ReconstructionModel)? {
        let unit = 0.0...1.0
        guard let depth = depthImage(tensor, lens: lens), let reliability = model.reliability, unit.contains(reliability),
              let threshold = model.scaleThreshold, unit.contains(threshold)
        else { return nil }
        return HostReconstruction(identity: identity(model), scaleThreshold: threshold, output: Reconstruction(depth: depth, reliability: reliability))
    }

    private static func completion(_ model: ServedModel, _ tensor: Tensor, lens: LensParameters) -> (any DepthCompletionModel)? {
        depthImage(tensor, lens: lens).map { HostCompletion(identity: identity(model), output: $0) }
    }

    /// The scores with the bundled form's scale, photo pixels per score pixel: the scores' longer
    /// side is the square's side.
    private static func segmenter(_ model: ServedModel, _ tensor: Tensor, photo: PixelSize) -> (any SegmenterModel)? {
        guard tensor.shape.count == 3, tensor.shape[0] == FoodList.classCount, tensor.shape.allSatisfy({ $0 > 0 }),
              let values = tensor.floats, values.allSatisfy({ $0.isFinite })
        else { return nil }
        let size = PixelSize(width: tensor.shape[2], height: tensor.shape[1])
        let side = max(size.width, size.height)
        let scores = ClassScores(
            size: size, classCount: tensor.shape[0], scale: Double(max(photo.width, photo.height)) / Double(side),
            values: values.map { Float16($0) }
        )
        return HostSegmenter(identity: identity(model), inputSide: side, output: scores)
    }
}

/// A served reconstruction: the host's output for the capture's top-down photo.
struct HostReconstruction: ReconstructionModel {
    let identity: ModelIdentity
    let scaleThreshold: Double
    let output: Reconstruction

    func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
        output
    }
}

/// A served completed surface for the capture's top-down photo.
struct HostCompletion: DepthCompletionModel {
    let identity: ModelIdentity
    let output: DepthImage

    func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
        output
    }
}

/// A served segmentation of the capture's top-down photo, given in 1-view only, where the segmenter
/// runs once.
struct HostSegmenter: SegmenterModel {
    let identity: ModelIdentity
    let foodListVersion = FoodList.version
    /// The host model's square side, recorded as the bundled model's is.
    let inputSide: Int
    let output: ClassScores

    func scores(for input: LetterboxedImage) async throws -> ClassScores {
        output
    }
}
