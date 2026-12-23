import CoreML
import Dispatch
import Foundation
import Platform
import Synchronization

/// Why a bundled model is not used: what its load checks found (estimation design, Segmenter and
/// Shape models).
public struct ModelLoadError: Error, Equatable {
    /// The part of the contract the file fails; a raw value is the log line's `reason`.
    public enum Reason: String, Sendable {
        case missing, unreadable, version, threshold, input, output
        case foodList = "food_list"
    }

    public var role: ModelRole
    public var reason: Reason

    public init(role: ModelRole, reason: Reason) {
        self.role = role
        self.reason = reason
    }

    /// What the `error` pair names, in at most three words (7.2).
    public var kind: String {
        let model = role.rawValue.replacingOccurrences(of: "_", with: " ")
        return reason == .missing ? "no \(model)" : "\(model) invalid"
    }
}

/// A loaded model gave something its contract does not allow, or was given a depth map it cannot take.
enum CoreMLRunError: Error, Equatable {
    case input, output
}

/// What a model file says of itself: its inputs, outputs and the metadata training stamped.
struct ModelContract: Sendable, Equatable {
    enum Feature: Sendable, Equatable {
        case array([Int])
        case image(PixelSize)
        case other
    }

    var inputs: [String: Feature]
    var outputs: [String: Feature]
    var metadata: [String: String]

    init(inputs: [String: Feature], outputs: [String: Feature], metadata: [String: String]) {
        self.inputs = inputs
        self.outputs = outputs
        self.metadata = metadata
    }

    init(_ description: MLModelDescription) {
        inputs = description.inputDescriptionsByName.mapValues(Self.feature)
        outputs = description.outputDescriptionsByName.mapValues(Self.feature)
        metadata = description.metadata[.creatorDefinedKey] as? [String: String] ?? [:]
    }

    private static func feature(_ description: MLFeatureDescription) -> Feature {
        if let array = description.multiArrayConstraint { return .array(array.shape.map(\.intValue)) }
        if let image = description.imageConstraint { return .image(PixelSize(width: image.pixelsWide, height: image.pixelsHigh)) }
        return .other
    }

    /// `bundled` with the version training stamped (15.1); nil where there is none.
    var identity: ModelIdentity? {
        guard let version = metadata["medata.modelVersion"], !version.isEmpty else { return nil }
        return ModelIdentity(source: .bundled, version: version)
    }

    /// The licence record About shows; one that says so where the file carries none.
    var licence: LicenceRecord {
        metadata["medata.licenceRecord"].flatMap { try? JSONDecoder().decode(LicenceRecord.self, from: Data($0.utf8)) }
            ?? LicenceRecord(sources: [], strictest: [], note: "licence not recorded")
    }
}

/// A compiled model file: its contract, read without loading the model, and the way to load it.
struct CoreMLFile: Sendable {
    /// Runs the loaded model once, from inputs to outputs by name.
    typealias Run = @Sendable ([String: MLFeatureValue]) async throws -> [String: MLFeatureValue]

    let contract: ModelContract
    /// Loads the model; it stays in memory while the closure it gives is held.
    let load: @Sendable () async throws -> Run

    init(contract: ModelContract, load: @escaping @Sendable () async throws -> Run) {
        self.contract = contract
        self.load = load
    }

    /// The `.mlmodelc` at `url`, loaded with `configuration`.
    init(url: URL, configuration: @escaping @Sendable () -> MLModelConfiguration) throws {
        contract = try Self.contract(of: MLModelAsset(url: url))
        load = {
            // Core ML allows concurrent calls of the asynchronous prediction, though `MLModel` is not
            // marked `Sendable`.
            nonisolated(unsafe) let model = try await MLModel.load(contentsOf: url, configuration: configuration())
            return { inputs in
                let output = try await model.prediction(from: MLDictionaryFeatureProvider(dictionary: inputs))
                var values: [String: MLFeatureValue] = [:]
                for name in output.featureNames { values[name] = output.featureValue(for: name) }
                return values
            }
        }
    }

    /// Core ML gives the description only through a callback. The app needs it before its first
    /// screen and it is a small read, so this waits; the callback comes on a queue of Core ML's own.
    private static func contract(of asset: MLModelAsset) throws -> ModelContract {
        let answer = Answer()
        asset.modelDescription { description, error in
            answer.give(description.map { .success(ModelContract($0)) } ?? .failure(error ?? CoreMLRunError.output))
        }
        return try answer.wait()
    }

    private final class Answer: Sendable {
        private let result = Mutex<Result<ModelContract, any Error>?>(nil)
        private let given = DispatchSemaphore(value: 0)

        func give(_ value: Result<ModelContract, any Error>) {
            result.withLock { $0 = value }
            given.signal()
        }

        func wait() throws -> ModelContract {
            given.wait()
            return try result.withLock { $0 }!.get()
        }
    }
}

extension MLMultiArray {
    /// The top-left `height` by `width` of each of the array's `planes`, plane by plane then row by row.
    /// The last three axes are plane, row and column (the last two for one plane) and any before them
    /// hold one. Read through the strides: Core ML pads rows, so the storage is not dense.
    func values<Scalar: BinaryFloatingPoint>(_ type: Scalar.Type, planes: Int, height: Int, width: Int) throws -> [Scalar] {
        let shape = shape.map(\.intValue), strides = strides.map(\.intValue)
        let axes = shape.count
        guard axes >= 2, shape[axes - 1] >= width, shape[axes - 2] >= height, count == planes * shape[axes - 2] * shape[axes - 1],
              planes == 1 || shape[axes - 3] == planes
        else { throw CoreMLRunError.output }
        let step = (plane: planes == 1 ? 0 : strides[axes - 3], row: strides[axes - 2], column: strides[axes - 1])
        func gather<Source: BinaryFloatingPoint>(_ source: Source.Type) -> [Scalar] {
            withUnsafeBytes { bytes in
                let stored = bytes.baseAddress!.assumingMemoryBound(to: Source.self)
                return [Scalar](unsafeUninitializedCapacity: planes * height * width) { values, filled in
                    for plane in 0..<planes {
                        for y in 0..<height {
                            let row = stored + plane * step.plane + y * step.row
                            if step.column == 1, Source.self == Scalar.self {
                                let same = UnsafeRawPointer(row).assumingMemoryBound(to: Scalar.self)
                                (values.baseAddress! + filled).initialize(from: same, count: width)
                            } else {
                                for x in 0..<width { (values.baseAddress! + filled + x).initialize(to: Scalar(row[x * step.column])) }
                            }
                            filled += width
                        }
                    }
                }
            }
        }
        switch dataType {
        case .float16: return gather(Float16.self)
        case .float32: return gather(Float.self)
        case .double: return gather(Double.self)
        default: throw CoreMLRunError.output
        }
    }
}

extension MLFeatureValue {
    /// An array of `shape` holding `values`, row-major.
    static func holding<Scalar: MLShapedArrayScalar>(_ values: [Scalar], shape: [Int]) throws -> MLFeatureValue {
        guard values.count == shape.reduce(1, *) else { throw CoreMLRunError.input }
        return MLFeatureValue(multiArray: MLMultiArray(MLShapedArray(scalars: values, shape: shape)))
    }
}
