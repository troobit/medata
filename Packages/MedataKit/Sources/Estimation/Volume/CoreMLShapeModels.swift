import CoreML
import CoreVideo
import Foundation
import Platform

/// The bundled reconstruction model, `Reconstruction.mlpackage` (estimation design, Shape models):
/// inputs `image` and, where the model declares it, `focal`; outputs `depth` in metres and
/// `reliability`.
public struct CoreMLReconstruction: ReconstructionModel {
    public let identity: ModelIdentity
    public let scaleThreshold: Double
    public let licence: LicenceRecord?
    private let model: any CoreMLModel
    private let image: PixelSize
    /// The form of the `focal` input, where the model has one.
    private let focal: DeclaredModel.Feature?

    /// The one place the reconstruction model's compute units are set: the CPU alone. On every unit a
    /// large model takes more memory than iOS gives the app, which is then ended (estimation Q71).
    public static var configuration: MLModelConfiguration {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        return configuration
    }

    /// Refused with no version, no `medata.scaleThreshold`, or an output that is not one depth channel.
    public init(_ model: any CoreMLModel) throws {
        let declared = model.declared
        let version = try declared.version(for: .reconstruction)
        guard let threshold = declared.metadata[ModelMetadata.scaleThreshold].flatMap(Double.init) else {
            throw ModelRefusal(role: .reconstruction, reason: .noThreshold)
        }
        guard ShapeModel.isOneDepthChannel(declared.outputs["depth"]), declared.outputs["reliability"] != nil else {
            throw ModelRefusal(role: .reconstruction, reason: .output)
        }
        self.model = model
        identity = ModelIdentity(source: .bundled, version: version)
        scaleThreshold = threshold
        licence = declared.licence
        image = try ShapeModel.imageSize(declared, role: .reconstruction)
        focal = declared.inputs["focal"]
    }

    public func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
        let input = try ShapeModel.Input(photo: photo, size: image)
        var features: [String: MLFeatureValue] = ["image": MLFeatureValue(pixelBuffer: input.buffer)]
        // The phone's focal length in pixels of the image the model takes.
        let fx = lens.fx * Double(input.content.width) / Double(lens.size.width)
        switch focal {
        case .array(let shape, let type): features["focal"] = try MLFeatureValue(multiArray: .filled(shape: shape, type: type, values: [Float(fx)]))
        case .double: features["focal"] = MLFeatureValue(double: fx)
        case .image, .other, nil: break
        }
        let answer = try await model.prediction(from: MLDictionaryFeatureProvider(dictionary: features))
        guard let reliability = answer.featureValue(for: "reliability").flatMap(ShapeModel.number) else {
            throw ModelAnswerError(role: .reconstruction)
        }
        let depth = try ShapeModel.depth(answer, input: input, lens: lens, role: .reconstruction)
        return Reconstruction(depth: depth, reliability: min(1, max(0, reliability)))
    }
}

/// The bundled depth-completion model, `DepthCompletion.mlpackage` (estimation design, Shape
/// models): inputs `image` and `prompt`, the sensor's depth in metres; output `depth` in metres.
public struct CoreMLDepthCompletion: DepthCompletionModel {
    public let identity: ModelIdentity
    public let licence: LicenceRecord?
    private let model: any CoreMLModel
    private let image: PixelSize
    private let prompt: (rank: Int, type: MLMultiArrayDataType)

    /// The one place the depth-completion model's compute units are set: the CPU alone. Its
    /// package is in 32 bits, which the Neural Engine does not run, and a model loaded at each
    /// estimate has its answer sooner from the CPU than from the graphics processor (training Q82).
    public static var configuration: MLModelConfiguration {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        return configuration
    }

    /// Refused with no version.
    public init(_ model: any CoreMLModel) throws {
        let declared = model.declared
        let version = try declared.version(for: .depthCompletion)
        guard ShapeModel.isOneDepthChannel(declared.outputs["depth"]) else { throw ModelRefusal(role: .depthCompletion, reason: .output) }
        guard case .array(let shape, let type) = declared.inputs["prompt"], shape.count >= 2 else {
            throw ModelRefusal(role: .depthCompletion, reason: .input)
        }
        self.model = model
        identity = ModelIdentity(source: .bundled, version: version)
        licence = declared.licence
        image = try ShapeModel.imageSize(declared, role: .depthCompletion)
        prompt = (shape.count, type)
    }

    public func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
        let input = try ShapeModel.Input(photo: photo, size: image)
        // Every reading at the map's own size, whatever its confidence. A pixel the sensor gave no
        // distance for is 0, the value a depth map holds for none, since `NaN` would spread
        // through the network.
        let metres = depth.distances.map { $0.isFinite ? $0 / 1000 : 0 }
        let shape = [Int](repeating: 1, count: prompt.rank - 2) + [depth.size.height, depth.size.width]
        let features: [String: MLFeatureValue] = [
            "image": MLFeatureValue(pixelBuffer: input.buffer),
            "prompt": try MLFeatureValue(multiArray: .filled(shape: shape, type: prompt.type, values: metres)),
        ]
        let answer = try await model.prediction(from: MLDictionaryFeatureProvider(dictionary: features))
        return try ShapeModel.depth(answer, input: input, lens: lens, role: .depthCompletion)
    }
}

/// What the two shape models share: the photo as they take it and the depth they give.
enum ShapeModel {
    /// The photo scaled to the model's input size with its aspect kept, bilinear, at the top-left,
    /// black elsewhere. Normalisation is inside the model file.
    struct Input {
        let buffer: CVPixelBuffer
        let size: PixelSize
        /// The photo's part of the input.
        let content: PixelSize

        init(photo data: Data, size: PixelSize) throws {
            let photo = try PhotoDecoder.decode(data)
            let scale = min(Double(size.width) / Double(photo.size.width), Double(size.height) / Double(photo.size.height))
            let content = PixelSize(
                width: min(size.width, max(1, Int((Double(photo.size.width) * scale).rounded()))),
                height: min(size.height, max(1, Int((Double(photo.size.height) * scale).rounded())))
            )
            var made: CVPixelBuffer?
            let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
            guard CVPixelBufferCreate(nil, size.width, size.height, kCVPixelFormatType_32BGRA, attributes, &made) == kCVReturnSuccess,
                  let buffer = made
            else { throw PhotoDecoder.Failure() }
            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { throw PhotoDecoder.Failure() }
            let row = CVPixelBufferGetBytesPerRow(buffer)
            // Black, opaque, everywhere the photo does not cover.
            for y in 0..<size.height {
                let line = base + y * row
                line.update(repeating: 0, count: size.width * 4)
                for x in 0..<size.width {
                    line[x * 4 + 3] = 255
                }
            }
            // Each pixel's centre is mapped to the photo and read from the four pixels round it, as `Letterbox` does.
            let (source, width) = (photo.rgb, photo.size.width)
            let columns = (0..<content.width).map { Sample(at: $0, of: content.width, in: width) }
            for y in 0..<content.height {
                let sample = Sample(at: y, of: content.height, in: photo.size.height)
                for x in 0..<content.width {
                    let column = columns[x]
                    let pixel = base + y * row + x * 4
                    for channel in 0..<3 {
                        func at(_ px: Int, _ py: Int) -> Float { Float(source[(py * width + px) * 3 + channel]) }
                        let upper = at(column.low, sample.low) * (1 - column.fraction) + at(column.high, sample.low) * column.fraction
                        let lower = at(column.low, sample.high) * (1 - column.fraction) + at(column.high, sample.high) * column.fraction
                        // Blue, green, red: the buffer's order.
                        pixel[2 - channel] = UInt8((upper * (1 - sample.fraction) + lower * sample.fraction).rounded())
                    }
                }
            }
            self.buffer = buffer
            self.size = size
            self.content = content
        }
    }

    /// The size of the `image` input; a model without an image input of a fixed size is refused.
    static func imageSize(_ declared: DeclaredModel, role: ModelRole) throws -> PixelSize {
        guard case .image(let size) = declared.inputs["image"], size.width > 0, size.height > 0 else {
            throw ModelRefusal(role: role, reason: .input)
        }
        return size
    }

    /// One depth channel: a multi-array whose dimensions before the last two are all 1.
    static func isOneDepthChannel(_ feature: DeclaredModel.Feature?) -> Bool {
        guard case .array(let shape, _) = feature, shape.count >= 2 else { return false }
        return shape.dropLast(2).allSatisfy { $0 == 1 }
    }

    /// A single value, as a multi-array of one element or a number.
    static func number(_ value: MLFeatureValue) -> Double? {
        switch value.type {
        case .multiArray: value.multiArrayValue.flatMap { $0.count >= 1 ? $0[0].doubleValue : nil }
        case .double: value.doubleValue
        default: nil
        }
    }

    /// The model's `depth` over the photo's part of its input, in millimetres, with the photo's
    /// lens parameters scaled to that part at the output's size. Metres become millimetres here
    /// and nowhere else.
    static func depth(_ answer: any MLFeatureProvider, input: Input, lens: LensParameters, role: ModelRole) throws -> DepthImage {
        guard let array = answer.featureValue(for: "depth")?.multiArrayValue, let output = array.planeSize else {
            throw ModelAnswerError(role: role)
        }
        let part = PixelSize(
            width: max(1, Int((Double(input.content.width) * Double(output.width) / Double(input.size.width)).rounded())),
            height: max(1, Int((Double(input.content.height) * Double(output.height) / Double(input.size.height)).rounded()))
        )
        guard let metres = try array.planes(cropTo: part, as: Float.self), metres.count == part.count * MemoryLayout<Float>.size else {
            throw ModelAnswerError(role: role)
        }
        let millimetres = metres.withUnsafeBytes { $0.bindMemory(to: Float.self).map { $0 * 1000 } }
        return DepthImage(size: part, lens: lens.scaled(to: part), millimetres: millimetres)
    }
}
