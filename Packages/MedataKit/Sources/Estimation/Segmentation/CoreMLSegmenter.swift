import CoreML
import Platform

/// The bundled segmenter (estimation design, Segmenter). Its input side, version and food list are
/// read from the file; a file that fails the contract is refused when this is made. The model is
/// loaded at the first photo and kept, as the live camera runs it several times a second.
struct CoreMLSegmenter: SegmenterModel {
    let identity: ModelIdentity
    let foodListVersion: String
    let inputSide: Int
    let licence: LicenceRecord
    private let input: String
    private let output: String
    private let model: KeptModel

    /// The one place the compute units are set. They are the same for every capture of a build, so one
    /// photo's scores do not depend on where the model ran.
    static var configuration: MLModelConfiguration {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        return configuration
    }

    /// `FoodDatabase.load` refuses a food database whose food list is not `FoodList`, so a segmenter
    /// that passes the check here has the database's food list too.
    init(_ file: CoreMLFile) throws(ModelLoadError) {
        let contract = file.contract
        let refusal = { (reason: ModelLoadError.Reason) in ModelLoadError(role: .segmenter, reason: reason) }
        guard let identity = contract.identity else { throw refusal(.version) }
        guard contract.inputs.count == 1, let (input, tensor) = contract.inputs.first, case .array(let shape) = tensor,
              shape.count == 4, shape[0] == 1, shape[1] == 3, shape[2] == shape[3], shape[3] > 0
        else { throw refusal(.input) }
        let side = shape[3]
        guard contract.outputs.count == 1, let (output, scores) = contract.outputs.first,
              scores == .array([1, FoodList.classCount, side, side])
        else { throw refusal(.output) }
        guard let foodListVersion = contract.metadata["medata.foodListVersion"], foodListVersion == FoodList.version else {
            throw refusal(.foodList)
        }
        self.identity = identity
        self.foodListVersion = foodListVersion
        inputSide = side
        licence = contract.licence
        self.input = input
        self.output = output
        model = KeptModel(file)
    }

    func scores(for image: LetterboxedImage) async throws -> ClassScores {
        let run = try await model.run()
        let values = try await run([input: .holding(image.values, shape: [1, 3, image.side, image.side])])
        guard let scores = values[output]?.multiArrayValue else { throw CoreMLRunError.output }
        return ClassScores(
            size: image.content, classCount: FoodList.classCount, scale: image.scale,
            values: try scores.values(Float16.self, planes: FoodList.classCount, height: image.content.height, width: image.content.width)
        )
    }
}

/// A model loaded once, by whichever photo comes first. A load that fails is tried again at the next.
private actor KeptModel {
    private let file: CoreMLFile
    private var loading: Task<CoreMLFile.Run, any Error>?

    init(_ file: CoreMLFile) {
        self.file = file
    }

    func run() async throws -> CoreMLFile.Run {
        let task = loading ?? Task { [file] in try await file.load() }
        loading = task
        do {
            return try await task.value
        } catch {
            if loading == task { loading = nil }
            throw error
        }
    }
}
