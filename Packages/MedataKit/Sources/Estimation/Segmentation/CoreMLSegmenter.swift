import CoreML
import Foundation
import Platform

/// The bundled segmenter, `Segmenter.mlpackage` (estimation design, Segmenter): one square input
/// of three channels, whose side is read from the model, and one score per class per pixel at
/// that side.
public struct CoreMLSegmenter: SegmenterModel {
    public let identity: ModelIdentity
    public let foodListVersion: String
    public let inputSide: Int
    public let licence: LicenceRecord?
    private let model: any CoreMLModel
    private let input: (name: String, shape: [Int], type: MLMultiArrayDataType)
    private let output: String

    /// The one place the segmenter's compute units are set, so every capture of a build is
    /// segmented the same way (estimation design, Determinism).
    public static var configuration: MLModelConfiguration {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        return configuration
    }

    /// Refused with no version, a class count other than the food list's, or a food-list version
    /// other than `FoodList.version` or the food database's.
    public init(_ model: any CoreMLModel, foodDatabaseFoodList: String? = nil) throws {
        let declared = model.declared
        let version = try declared.version(for: .segmenter)
        guard declared.outputs.count == 1, let (output, scores) = declared.outputs.first,
              case .array(let shape, _) = scores, shape.count >= 3, shape[shape.count - 3] == FoodList.classCount
        else { throw ModelRefusal(role: .segmenter, reason: .classCount) }
        let foodList = declared.metadata[ModelMetadata.foodListVersion]
        guard foodList == FoodList.version, foodDatabaseFoodList.map({ $0 == foodList }) ?? true else {
            throw ModelRefusal(role: .segmenter, reason: .foodList)
        }
        guard declared.inputs.count == 1, let (name, image) = declared.inputs.first, case .array(let inputShape, let type) = image,
              inputShape.count >= 3, inputShape[inputShape.count - 3] == 3, inputShape[inputShape.count - 1] == inputShape[inputShape.count - 2]
        else { throw ModelRefusal(role: .segmenter, reason: .input) }

        self.model = model
        identity = ModelIdentity(source: .bundled, version: version)
        foodListVersion = FoodList.version
        inputSide = inputShape[inputShape.count - 1]
        licence = declared.licence
        input = (name, inputShape, type)
        self.output = output
    }

    public func scores(for image: LetterboxedImage) async throws -> ClassScores {
        let array = try MLMultiArray.filled(shape: input.shape, type: input.type, values: image.values)
        let answer = try await model.prediction(from: MLDictionaryFeatureProvider(dictionary: [input.name: array]))
        // The photo's part of the square, at the top-left (Letterbox).
        guard let scores = answer.featureValue(for: output)?.multiArrayValue?.planes(cropTo: image.content),
              scores.count == FoodList.classCount * image.content.count
        else { throw ModelAnswerError(role: .segmenter) }
        return ClassScores(classes: FoodList.classCount, size: image.content, photo: image.photo, scores: scores.map { Float16($0) })
    }
}
