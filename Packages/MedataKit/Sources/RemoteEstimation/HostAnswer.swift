import Estimation
import Foundation

/// The host's answer for one capture: each model it served, ready to stand in for the bundled one.
struct HostAnswer: Sendable {
    /// The parts of the answer that hold a model's outputs, and the names its JSON part uses.
    enum Role: String, Decodable, CaseIterable {
        case reconstruction, completion, segmentation
    }

    /// One entry of the JSON part.
    private struct Served: Decodable {
        var role: Role
        var name: String
        var version: String
        /// The reconstruction's.
        var reliability: Double?
        var scaleThreshold: Double?

        var identity: ModelIdentity { ModelIdentity(source: .host, version: "\(name) \(version)") }
    }

    private struct Models: Decodable {
        var models: [Served]
    }

    var reconstruction: HostReconstruction?
    var completion: HostCompletion?
    var segmenter: HostSegmenter?
    /// The models asked for that the answer does not hold validly, with why.
    var failures: [(Role, HostFailure)] = []

    init() {}

    /// Nothing where the JSON part is missing or cannot be read.
    init?(_ body: Multipart, for input: CaptureInput) {
        guard let models = body.body("models").flatMap({ try? JSONDecoder().decode(Models.self, from: $0) })?.models else { return nil }
        for role in Role.allCases {
            guard let served = models.first(where: { $0.role == role }) else {
                // A host need not segment, and with no depth there is nothing to complete.
                let asked = role == .reconstruction || (role == .completion && input.top.depth != nil)
                if asked { failures.append((role, .absent)) }
                continue
            }
            let valid: Bool
            switch role {
            case .reconstruction:
                reconstruction = Self.reconstruction(served, body, input)
                valid = reconstruction != nil
            case .completion:
                completion = Self.depth(role, body, input).map { HostCompletion(identity: served.identity, depth: $0) }
                valid = completion != nil
            case .segmentation:
                segmenter = HostSegmenter(served.identity, body, input)
                valid = segmenter != nil
            }
            if !valid { failures.append((role, .invalid)) }
        }
    }

    private static func reconstruction(_ served: Served, _ body: Multipart, _ input: CaptureInput) -> HostReconstruction? {
        guard let reliability = served.reliability, (0...1).contains(reliability), let threshold = served.scaleThreshold, threshold.isFinite,
              let depth = depth(.reconstruction, body, input)
        else { return nil }
        return HostReconstruction(identity: served.identity, scaleThreshold: threshold, output: Reconstruction(depth: depth, reliability: reliability))
    }

    /// The `depth` tensor of a model's part: metres at the model's own output size, for the view of
    /// the top-down photo. They become millimetres here, once.
    private static func depth(_ role: Role, _ body: Multipart, _ input: CaptureInput) -> DepthImage? {
        guard let tensor = body.body(role.rawValue).flatMap({ try? TensorFile($0) })?.tensor("depth"), tensor.shape.count == 2,
              let metres = tensor.floats
        else { return nil }
        let size = PixelSize(width: tensor.shape[1], height: tensor.shape[0])
        let millimetres = metres.map { $0.isFinite && $0 > 0 ? $0 * 1000 : .nan }
        guard millimetres.contains(where: { !$0.isNaN }) else { return nil }
        return DepthImage(size: size, lens: input.top.lens.scaled(to: size), millimetres: millimetres)
    }
}

struct HostReconstruction: ReconstructionModel {
    let identity: ModelIdentity
    let scaleThreshold: Double
    let output: Reconstruction

    func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction { output }
}

struct HostCompletion: DepthCompletionModel {
    let identity: ModelIdentity
    let depth: DepthImage

    func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage { self.depth }
}

/// The host's class scores for the capture's photos.
struct HostSegmenter: SegmenterModel {
    let identity: ModelIdentity
    let foodListVersion = FoodList.version
    let inputSide: Int
    private let top: [Float16]
    /// The oblique photo as the pipeline prepares it, to know it by, with its scores.
    private let oblique: (photo: LetterboxedImage, scores: [Float16])?

    /// The `segmentation` part holds a tensor `top` and, in 2-view, `oblique`: the model's whole
    /// output, a score per class over its square, photo at the top-left as `Letterbox` places it.
    /// Nothing unless each photo of the capture has its scores.
    init?(_ identity: ModelIdentity, _ body: Multipart, _ input: CaptureInput) {
        guard let file = body.body(HostAnswer.Role.segmentation.rawValue).flatMap({ try? TensorFile($0) }),
              let top = file.tensor("top"), top.shape.count == 3, top.shape[0] == FoodList.classCount, top.shape[1] == top.shape[2],
              let scores = top.halves
        else { return nil }
        self.identity = identity
        inputSide = top.shape[1]
        self.top = scores
        if let frame = input.oblique {
            guard let tensor = file.tensor("oblique"), tensor.shape == top.shape, let scores = tensor.halves,
                  let photo = try? PhotoDecoder.decode(frame.photo)
            else { return nil }
            oblique = (Letterbox.make(photo, side: inputSide), scores)
        } else {
            oblique = nil
        }
    }

    func scores(for input: LetterboxedImage) async throws -> ClassScores {
        var square = top
        if let oblique, input == oblique.photo { square = oblique.scores }
        // Only the photo's part of the square is kept, as from the bundled model.
        var scores: [Float16] = []
        scores.reserveCapacity(FoodList.classCount * input.content.count)
        for index in 0..<FoodList.classCount {
            for y in 0..<input.content.height {
                let row = (index * inputSide + y) * inputSide
                scores += square[row..<(row + input.content.width)]
            }
        }
        return ClassScores(classes: FoodList.classCount, size: input.content, photo: input.photo, scores: scores)
    }
}
