import CoreML
import CoreVideo
import Dispatch
import Foundation
import Platform
import Synchronization

/// A Core ML model as the wrappers use it: what it declares, and one prediction. The app gives
/// the build's model files (`FileModel`); a test gives models it made.
public protocol CoreMLModel: Sendable {
    var declared: DeclaredModel { get }
    /// Loads the weights ahead of the first prediction, which loads them otherwise.
    func load() async throws
    func prediction(from input: any MLFeatureProvider) async throws -> any MLFeatureProvider
}

extension CoreMLModel {
    /// A model with no weights to load.
    public func load() async throws {}
}

/// What a Core ML model declares, read without its weights: its metadata, and the form of each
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

/// A model refused by its load checks, and which one it failed (estimation design: Load checks).
public struct ModelRefusal: Error, Equatable {
    public enum Reason: String, Sendable {
        /// The build has no file for the segmenter, the one model it must carry.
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

/// A compiled model file in the build. What it declares is read when this is made, with no weights;
/// the weights are loaded by `load()` or at the first prediction, and kept for as long as this lives.
final class FileModel: CoreMLModel {
    /// Runs the loaded model once, and holds it.
    typealias Predict = @Sendable (any MLFeatureProvider) async throws -> any MLFeatureProvider

    let declared: DeclaredModel
    private let read: @Sendable () async throws -> Predict
    /// The one load, under way or done; nothing before it is first asked for and after a load that failed.
    private let loading = Mutex<Task<Predict, any Error>?>(nil)

    init(declared: DeclaredModel, read: @escaping @Sendable () async throws -> Predict) {
        self.declared = declared
        self.read = read
    }

    convenience init(contentsOf url: URL, configuration: MLModelConfiguration) throws {
        // Neither class is marked `Sendable`. The configuration is not changed once given, and Core ML
        // documents a loaded model as safe to predict with from several threads.
        nonisolated(unsafe) let configuration = configuration
        self.init(declared: try Self.description(of: url)) {
            nonisolated(unsafe) let model = try await MLModel.load(contentsOf: url, configuration: configuration)
            return { try await model.prediction(from: $0) }
        }
    }

    func load() async throws {
        _ = try await loaded()
    }

    func prediction(from input: any MLFeatureProvider) async throws -> any MLFeatureProvider {
        try await loaded()(input)
    }

    private func loaded() async throws -> Predict {
        let task = loading.withLock { loading in
            let task = loading ?? Task { [read] in try await read() }
            loading = task
            return task
        }
        do {
            return try await task.value
        } catch {
            loading.withLock { if $0 == task { $0 = nil } }
            throw error
        }
    }

    /// Core ML gives the description through a callback, on a queue of its own, so waiting for it
    /// here returns on the main thread as well.
    private static func description(of url: URL) throws -> DeclaredModel {
        let asset = try MLModelAsset(url: url)
        let declared = Mutex<Result<DeclaredModel, any Error>>(.failure(CocoaError(.fileReadCorruptFile)))
        let answered = DispatchSemaphore(value: 0)
        asset.modelDescription { description, error in
            if let description {
                let read = DeclaredModel(description)
                declared.withLock { $0 = .success(read) }
            } else if let error {
                declared.withLock { $0 = .failure(error) }
            }
            answered.signal()
        }
        answered.wait()
        return try declared.withLock { $0 }.get()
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

    /// The values of the last three dimensions as `Scalar`s with no padding between them: each
    /// channel over the top-left `size` of its plane, row-major. Core ML copies them through the
    /// array's strides, whatever padding those skip. Leading dimensions are taken at index 0; an
    /// array of two dimensions is one channel. Nothing where the array is smaller than `size`.
    func planes<Scalar: MLShapedArrayScalar>(cropTo size: PixelSize, as _: Scalar.Type) throws -> Data? {
        let shape = self.shape.map(\.intValue)
        guard shape.count >= 2, shape[shape.count - 1] >= size.width, shape[shape.count - 2] >= size.height else { return nil }
        let channels = shape.count >= 3 ? shape[shape.count - 3] : 1
        let channelStride = shape.count >= 3 ? strides[shape.count - 3] : 0
        let part = [channels, size.height, size.width].map { NSNumber(value: $0) }
        let packed = [size.count, size.width, 1].map { NSNumber(value: $0) }
        var values = Data(count: channels * size.count * MemoryLayout<Scalar>.stride)
        try values.withUnsafeMutableBytes { values in
            try withUnsafeBytes { bytes in
                guard let from = bytes.baseAddress, let to = values.baseAddress else { return }
                let crop = try MLMultiArray(
                    dataPointer: UnsafeMutableRawPointer(mutating: from), shape: part, dataType: dataType, strides: [channelStride] + strides.suffix(2)
                )
                crop.transfer(to: try MLMultiArray(dataPointer: to, shape: part, dataType: Scalar.multiArrayDataType, strides: packed))
            }
        }
        return values
    }

    /// The size of the last two dimensions.
    var planeSize: PixelSize? {
        let shape = self.shape.map(\.intValue)
        guard shape.count >= 2 else { return nil }
        return PixelSize(width: shape[shape.count - 1], height: shape[shape.count - 2])
    }
}

extension MLComputeUnits {
    /// Every unit, but on the simulator the CPU alone: with `.all` there the segmenter scores 0 everywhere.
    static var working: MLComputeUnits {
        #if targetEnvironment(simulator)
        .cpuOnly
        #else
        .all
        #endif
    }
}
