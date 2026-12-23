import CoreML
import CoreVideo
import Foundation
import Platform

/// A loaded Core ML model as the wrappers use it: what it declares, and one prediction. The app
/// gives models Core ML loaded from the build's files; a test gives models it made.
public protocol CoreMLModel: Sendable {
    var declared: DeclaredModel { get }
    func prediction(from input: any MLFeatureProvider) async throws -> any MLFeatureProvider
}

/// What a Core ML model declares, read once when it loads: its metadata, and the form of each
/// input and output by name.
public struct DeclaredModel: Sendable, Equatable {
    public enum Feature: Sendable, Equatable {
        /// An image of a fixed size.
        case image(PixelSize)
        /// A multi-array; a flexible shape gives its default.
        case array(shape: [Int], type: MLMultiArrayDataType)
        case double
        case other
    }

    /// The creator-defined metadata, where the `medata.` keys are.
    public var metadata: [String: String]
    public var inputs: [String: Feature]
    public var outputs: [String: Feature]

    public init(metadata: [String: String], inputs: [String: Feature], outputs: [String: Feature]) {
        self.metadata = metadata
        self.inputs = inputs
        self.outputs = outputs
    }

    init(_ description: MLModelDescription) {
        metadata = description.metadata[.creatorDefinedKey] as? [String: String] ?? [:]
        inputs = description.inputDescriptionsByName.mapValues(Feature.init)
        outputs = description.outputDescriptionsByName.mapValues(Feature.init)
    }
}

extension DeclaredModel.Feature {
    init(_ description: MLFeatureDescription) {
        switch description.type {
        case .image:
            let constraint = description.imageConstraint
            self = constraint.map { .image(PixelSize(width: $0.pixelsWide, height: $0.pixelsHigh)) } ?? .other
        case .multiArray:
            let constraint = description.multiArrayConstraint
            self = constraint.map { .array(shape: $0.shape.map(\.intValue), type: $0.dataType) } ?? .other
        case .double:
            self = .double
        default:
            self = .other
        }
    }
}

/// The metadata keys a model is stamped with (training design, Carried into the build).
public enum ModelMetadata {
    public static let version = "medata.modelVersion"
    public static let foodListVersion = "medata.foodListVersion"
    public static let licenceRecord = "medata.licenceRecord"
    public static let scaleThreshold = "medata.scaleThreshold"
}

/// A model refused when it loads, and which check it failed (estimation design: Load checks).
public struct ModelRefusal: Error, Equatable {
    public enum Reason: String, Sendable {
        /// The build has no file for a model it must carry.
        case missing
        case noVersion, classCount, foodList, noThreshold
        /// An input the wrapper gives is absent or of another form.
        case input
        /// An output the wrapper reads is absent or of another form.
        case output
    }

    public var role: ModelRole
    public var reason: Reason

    public init(role: ModelRole, reason: Reason) {
        self.role = role
        self.reason = reason
    }
}

extension DeclaredModel {
    /// `medata.modelVersion`; a model without one is refused.
    func version(for role: ModelRole) throws -> String {
        guard let version = metadata[ModelMetadata.version], !version.isEmpty else { throw ModelRefusal(role: role, reason: .noVersion) }
        return version
    }

    /// `medata.licenceRecord`, the record About shows (platform 8.4); nothing where it is absent or unreadable.
    var licence: LicenceRecord? {
        metadata[ModelMetadata.licenceRecord].flatMap { try? JSONDecoder().decode(LicenceRecord.self, from: Data($0.utf8)) }
    }
}

/// A model Core ML loaded from a compiled file in the build.
struct LoadedModel: CoreMLModel {
    // `MLModel` is not marked `Sendable`; Core ML documents a loaded model as safe to predict
    // with from several threads, and nothing here changes it after loading.
    nonisolated(unsafe) private let model: MLModel
    let declared: DeclaredModel

    init(contentsOf url: URL, configuration: MLModelConfiguration) throws {
        model = try MLModel(contentsOf: url, configuration: configuration)
        declared = DeclaredModel(model.modelDescription)
    }

    func prediction(from input: any MLFeatureProvider) async throws -> any MLFeatureProvider {
        try await model.prediction(from: input)
    }
}

/// A model's answer that is not in the form it declared. The stage that ran the model reports it
/// as that model's failure (7.2).
struct ModelAnswerError: Error {
    var role: ModelRole
}

extension MLMultiArray {
    /// A multi-array of `shape` in the given type, holding `values` in row-major order.
    static func filled(shape: [Int], type: MLMultiArrayDataType, values: [Float]) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: type)
        let count = shape.reduce(1, *)
        array.withUnsafeMutableBytes { bytes, strides in
            // Each index's offset, through the array's own strides.
            var index = [Int](repeating: 0, count: shape.count)
            for position in 0..<count {
                let offset = zip(index, strides).reduce(0) { $0 + $1.0 * $1.1 }
                let value = values[position]
                switch type {
                case .float16: bytes.storeBytes(of: Float16(value), toByteOffset: offset * 2, as: Float16.self)
                case .double: bytes.storeBytes(of: Double(value), toByteOffset: offset * 8, as: Double.self)
                case .int32: bytes.storeBytes(of: Int32(value), toByteOffset: offset * 4, as: Int32.self)
                default: bytes.storeBytes(of: value, toByteOffset: offset * 4, as: Float.self)
                }
                for axis in index.indices.reversed() {
                    index[axis] += 1
                    if index[axis] < shape[axis] { break }
                    index[axis] = 0
                }
            }
        }
        return array
    }

    /// The values of the last three dimensions, read through the array's strides, whatever padding
    /// they skip: each channel over the top-left `size` of its plane, row-major. Leading
    /// dimensions are taken at index 0; an array of two dimensions is one channel. Nothing where
    /// the array is smaller than `size` or its type is not a number Core ML gives.
    func planes(cropTo size: PixelSize) -> [Float]? {
        let shape = self.shape.map(\.intValue)
        let strides = self.strides.map(\.intValue)
        guard shape.count >= 2, shape[shape.count - 1] >= size.width, shape[shape.count - 2] >= size.height else { return nil }
        let channels = shape.count >= 3 ? shape[shape.count - 3] : 1
        let channelStride = shape.count >= 3 ? strides[shape.count - 3] : 0
        let (rowStride, columnStride) = (strides[shape.count - 2], strides[shape.count - 1])
        let type = dataType
        guard [.float16, .float32, .double, .int32].contains(type) else { return nil }
        return withUnsafeBytes { bytes in
            var values = [Float]()
            values.reserveCapacity(channels * size.count)
            for channel in 0..<channels {
                for y in 0..<size.height {
                    for x in 0..<size.width {
                        let offset = channel * channelStride + y * rowStride + x * columnStride
                        switch type {
                        case .float16: values.append(Float(bytes.loadUnaligned(fromByteOffset: offset * 2, as: Float16.self)))
                        case .double: values.append(Float(bytes.loadUnaligned(fromByteOffset: offset * 8, as: Double.self)))
                        case .int32: values.append(Float(bytes.loadUnaligned(fromByteOffset: offset * 4, as: Int32.self)))
                        default: values.append(bytes.loadUnaligned(fromByteOffset: offset * 4, as: Float.self))
                        }
                    }
                }
            }
            return values
        }
    }

    /// The size of the last two dimensions.
    var planeSize: PixelSize? {
        let shape = self.shape.map(\.intValue)
        guard shape.count >= 2 else { return nil }
        return PixelSize(width: shape[shape.count - 1], height: shape[shape.count - 2])
    }
}
