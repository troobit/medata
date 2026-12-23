import CoreML
import CoreVideo
import Foundation
import Platform

// The bundled shape models (estimation design, Shape models). Each is checked from its file when it is
// made, then loaded for each run and let go after it, so that no two are in memory at once (14.4).

/// The bundled reconstruction model.
struct CoreMLReconstruction: ReconstructionModel {
    let identity: ModelIdentity
    let scaleThreshold: Double
    let licence: LicenceRecord
    private let file: CoreMLFile
    private let input: PixelSize
    /// The `focal` input's shape, where the model takes it.
    private let focal: [Int]?

    /// The one place this model's compute units are set.
    static var configuration: MLModelConfiguration {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        return configuration
    }

    init(_ file: CoreMLFile) throws(ModelLoadError) {
        let contract = file.contract
        let refusal = { (reason: ModelLoadError.Reason) in ModelLoadError(role: .reconstruction, reason: reason) }
        guard let identity = contract.identity else { throw refusal(.version) }
        // Training stamps 2 where it found no threshold, which no capture reaches.
        guard let threshold = contract.metadata["medata.scaleThreshold"].flatMap(Double.init), threshold.isFinite, threshold >= 0 else {
            throw refusal(.threshold)
        }
        guard case .image(let input)? = contract.inputs["image"] else { throw refusal(.input) }
        switch contract.inputs["focal"] {
        case .array(let shape) where shape.reduce(1, *) == 1: focal = shape
        case nil: focal = nil
        default: throw refusal(.input)
        }
        guard contract.givesOneDepthChannel, contract.outputs["reliability"] != nil else { throw refusal(.output) }
        self.identity = identity
        self.input = input
        self.file = file
        scaleThreshold = threshold
        licence = contract.licence
    }

    func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
        let input = try ShapeModelInput(photo: photo, lens: lens, size: input)
        var inputs = ["image": input.image]
        if let focal { inputs["focal"] = try .holding([Float(input.lens.fx)], shape: focal) }
        let run = try await file.load()
        let outputs = try await run(inputs)
        guard let reliability = outputs["reliability"]?.multiArrayValue, reliability.count == 1 else { throw CoreMLRunError.output }
        let value = reliability[0].doubleValue
        return Reconstruction(depth: try input.depthImage(outputs), reliability: value.isFinite ? min(max(value, 0), 1) : 0)
    }
}

/// The bundled depth-completion model.
struct CoreMLDepthCompletion: DepthCompletionModel {
    let identity: ModelIdentity
    let licence: LicenceRecord
    private let file: CoreMLFile
    private let input: PixelSize
    private let prompt: [Int]

    /// The one place this model's compute units are set.
    static var configuration: MLModelConfiguration {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        return configuration
    }

    init(_ file: CoreMLFile) throws(ModelLoadError) {
        let contract = file.contract
        let refusal = { (reason: ModelLoadError.Reason) in ModelLoadError(role: .depthCompletion, reason: reason) }
        guard let identity = contract.identity else { throw refusal(.version) }
        guard case .image(let input)? = contract.inputs["image"], case .array(let prompt)? = contract.inputs["prompt"] else {
            throw refusal(.input)
        }
        guard contract.givesOneDepthChannel else { throw refusal(.output) }
        self.identity = identity
        self.input = input
        self.prompt = prompt
        self.file = file
        licence = contract.licence
    }

    /// The prompt is every reading the sensor gave, whatever its confidence, and 0 where it gave none.
    func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
        guard Array(prompt.suffix(2)) == [depth.size.height, depth.size.width] else { throw CoreMLRunError.input }
        let input = try ShapeModelInput(photo: photo, lens: lens, size: input)
        let metres = depth.millimetres.map { $0.isFinite ? $0 / 1000 : 0 }
        let inputs = ["image": input.image, "prompt": try MLFeatureValue.holding(metres, shape: prompt)]
        let run = try await file.load()
        return try input.depthImage(try await run(inputs))
    }
}

extension ModelContract {
    /// `depth` is rows by columns, with nothing but ones before them.
    fileprivate var givesOneDepthChannel: Bool {
        guard case .array(let shape)? = outputs["depth"], shape.count >= 2 else { return false }
        return shape.allSatisfy { $0 > 0 } && shape.dropLast(2).allSatisfy { $0 == 1 }
    }
}

/// A shape model's `image` input: the photo scaled to the input's size with its aspect kept, at the
/// top-left, and black beside it where the aspects differ. Normalisation is inside the model file.
struct ShapeModelInput {
    let image: MLFeatureValue
    /// The photo's lens in the pixels of its part of the input.
    let lens: LensParameters
    private let photoLens: LensParameters
    private let size: PixelSize

    init(photo: Data, lens: LensParameters, size: PixelSize) throws {
        let decoded = try PhotoDecoder.decode(photo)
        let (content, scale) = PhotoScaling.fit(decoded.size, in: size)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, size.width, size.height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made
        )
        guard let buffer = made, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw CoreMLRunError.input }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw CoreMLRunError.input }
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        base.initializeMemory(as: UInt8.self, repeating: 0, count: row * size.height)
        // Blue, green, red: the reverse of the photo's order.
        PhotoScaling.resample(decoded, to: content, scale: scale) { x, y, channel, value in
            pixels[y * row + x * 4 + 2 - channel] = UInt8(value.rounded())
        }
        image = MLFeatureValue(pixelBuffer: buffer)
        self.lens = lens.scaled(to: content)
        photoLens = lens
        self.size = size
    }

    /// The model's `depth` as a depth image of the photo: its part of the output, which may be of
    /// another size than the input.
    func depthImage(_ outputs: [String: MLFeatureValue]) throws -> DepthImage {
        guard let depth = outputs["depth"]?.multiArrayValue, depth.shape.count >= 2 else { throw CoreMLRunError.output }
        let output = PixelSize(width: depth.shape[depth.shape.count - 1].intValue, height: depth.shape[depth.shape.count - 2].intValue)
        let part = { (content: Int, input: Int, output: Int) in
            min(output, max(1, Int((Double(content) * Double(output) / Double(input)).rounded())))
        }
        let content = PixelSize(
            width: part(lens.size.width, size.width, output.width), height: part(lens.size.height, size.height, output.height)
        )
        return DepthImage(
            metres: try depth.values(Float.self, planes: 1, height: content.height, width: content.width), size: content, photoLens: photoLens
        )
    }
}
