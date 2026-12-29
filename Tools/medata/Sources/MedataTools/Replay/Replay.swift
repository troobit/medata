import Estimation
import Foundation
import Synchronization
import Training

/// Runs capture bundles through the phone's own estimator (training design, Replay): with what
/// each bundle names, or with what is given in its place.
struct Replay: Sendable {
    /// Where a file given cannot be loaded, no bundle can be replayed as asked.
    var models: Result<GivenModels, Refusal> = .success(GivenModels())
    var foodDatabase: FoodDatabase?
    /// Its factors take the place of those of the database in use.
    var calibration: CalibrationFile?
    var order: EstimateOrder?
    /// Whether a model given is run, by its identity and that of the recorded output, where there
    /// is one. A model that is not run leaves the recorded output in use.
    var runs: @Sendable (_ given: ModelIdentity, _ recorded: ModelIdentity?) -> Bool = { $0 != $1 }
    /// Without the recorded outputs every model given is run, and one that is not given is none.
    var usesRecorded = true
    /// How long each run of a model is waited for.
    var limit: @Sendable () -> Duration = { ModelWait.standard }

    /// The attempt as the estimator now gives it. Throws a `Refusal` where the bundle cannot be replayed.
    func run(_ bundle: CaptureBundle) async throws -> AttemptRecord {
        let given = try models.get()
        let recorded = usesRecorded ? bundle.modelOutputs : nil
        func isRun(_ role: ModelRole) -> Bool {
            given.identity(of: role).map { !usesRecorded || runs($0, bundle.identity(of: role)) } ?? false
        }

        let segmenter: any SegmenterModel
        if let model = given.segmenter, isRun(.segmenter) {
            segmenter = model
        } else {
            guard let recorded else { throw Refusal(usesRecorded ? "the phone recorded no model output, and no segmenter is given" : "there is no segmenter to run") }
            guard bundle.manifest.foodListVersion == FoodList.version else {
                throw Refusal("its segmentation is for the food list \(bundle.manifest.foodListVersion)")
            }
            segmenter = RecordedSegmenter(recorded)
        }
        let models = ReplayModels(
            segmenterInUse: segmenter, reconstructionGiven: isRun(.reconstruction) ? given.reconstruction : nil,
            depthCompletionGiven: isRun(.depthCompletion) ? given.depthCompletion : nil, recorded: recorded?.volume
        )

        let order = order ?? bundle.order
        let wait = ModelWait(limit: limit)
        let volume = ReplayVolume(
            standard: MacVolume(standard: StandardVolume(models: models, order: order, wait: wait)),
            recorded: isRun(.reconstruction) || isRun(.depthCompletion) ? nil : recorded
        )
        var input = bundle.input
        // The user's own order would be taken before the one given.
        if self.order != nil { input.settings.estimateOrder = nil }
        return await Estimator(models: models, foodDatabase: try database(for: bundle), order: order, volume: volume, wait: wait).run(input)
    }

    /// The food database a bundle is replayed with: the one given or its own, with the calibration given.
    func database(for bundle: CaptureBundle) throws -> FoodDatabase {
        var database: FoodDatabase
        if let foodDatabase {
            database = foodDatabase
        } else {
            do { database = try FoodDatabase.load(bundle.foodDatabase) } catch { throw Refusal("its food database cannot be used: \(error)") }
        }
        if let calibration { database = try database.calibrated(by: calibration) }
        return database
    }
}

extension CaptureBundle {
    /// The model the bundle holds an output of.
    func identity(of role: ModelRole) -> ModelIdentity? {
        guard let modelOutputs else { return nil }
        return role == .segmenter ? modelOutputs.segmenter : modelOutputs.volume?.models.first { $0.role == role }?.identity
    }
}

// MARK: What was recorded, given again

/// The models of one replay: each is one given, or gives what the phone recorded of it. A shape
/// model with neither is none, as in a build without it.
private struct ReplayModels: ModelProvider {
    var segmenterInUse: any SegmenterModel
    var reconstructionGiven: (any ReconstructionModel)?
    var depthCompletionGiven: (any DepthCompletionModel)?
    var recorded: VolumeModelOutput?

    func segmenter() -> any SegmenterModel { segmenterInUse }

    func reconstruction() throws -> (any ReconstructionModel)? {
        if let reconstructionGiven { return PrintingReconstruction(model: reconstructionGiven) }
        return try recorded.flatMap(RecordedReconstruction.init)
    }

    func depthCompletion() throws -> (any DepthCompletionModel)? {
        if let depthCompletionGiven { return PrintingCompletion(model: depthCompletionGiven) }
        return try recorded.flatMap(RecordedCompletion.init)
    }
}

/// Prints the error of a shape model given to standard error: the estimator keeps only that it failed.
private func printingError<Output>(of role: ModelRole, _ run: () async throws -> Output) async throws -> Output {
    do { return try await run() } catch {
        try? FileHandle.standardError.write(contentsOf: Data("\(role.rawValue): \(error)\n".utf8))
        throw error
    }
}

private struct PrintingReconstruction: ReconstructionModel {
    let model: any ReconstructionModel
    var identity: ModelIdentity { model.identity }
    var scaleThreshold: Double { model.scaleThreshold }

    func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
        try await printingError(of: .reconstruction) { try await model.reconstruct(photo: photo, lens: lens) }
    }
}

private struct PrintingCompletion: DepthCompletionModel {
    let model: any DepthCompletionModel
    var identity: ModelIdentity { model.identity }

    func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
        try await printingError(of: .depthCompletion) { try await model.complete(photo: photo, lens: lens, depth: depth) }
    }
}

/// The volume step where the Mac runs the shape models. The phone goes on without one that gives no
/// answer; here it is an error, as figures made without a model say nothing of it (8.3).
struct MacVolume: VolumeMeasuring {
    /// Named as the phone names a segmenter's failure: `reconstruction.timeout`.
    private struct NoAnswer: EstimateError {
        let kind: String
    }

    let standard: StandardVolume

    func prepare(_ request: VolumeRequest) async throws -> VolumeModelOutput {
        let output = try await standard.prepare(request)
        if let run = output.runs?.first(where: { $0.result != .answered }) {
            throw VolumeFailure(output: output, cause: NoAnswer(kind: "\(run.role.rawValue).\(run.result.rawValue)"))
        }
        return output
    }

    func measure(_ request: VolumeRequest, _ models: VolumeModelOutput) -> VolumeResult {
        standard.measure(request, models)
    }
}

/// The volume step of one replay. Where every food is where it was and no shape model is run, the
/// recorded output is given back untouched, the points placed from the two photos included.
private struct ReplayVolume: VolumeMeasuring {
    var standard: MacVolume
    /// Nothing where a shape model is run.
    var recorded: ModelOutputs?

    func prepare(_ request: VolumeRequest) async throws -> VolumeModelOutput {
        if let recorded, let output = recorded.volume, recorded.foods.top == request.top.mask, recorded.foods.oblique == request.oblique?.mask {
            return output
        }
        return try await standard.prepare(request)
    }

    func measure(_ request: VolumeRequest, _ models: VolumeModelOutput) -> VolumeResult {
        standard.measure(request, models)
    }
}

/// Gives the recorded scores of the top-down photo, then of the oblique one: the estimator asks in that order.
private final class RecordedSegmenter: SegmenterModel {
    let identity: ModelIdentity
    let foodListVersion = FoodList.version
    let inputSide: Int
    private let scores: Mutex<[ClassScores]>

    init(_ outputs: ModelOutputs) {
        identity = outputs.segmenter
        inputSide = outputs.segmenterInputSide
        scores = Mutex([outputs.top] + (outputs.oblique.map { [$0] } ?? []))
    }

    func scores(for input: LetterboxedImage) throws -> ClassScores {
        try scores.withLock { scores in
            guard !scores.isEmpty else { throw Refusal("the bundle has no scores for a photo") }
            return scores.removeFirst()
        }
    }
}

/// The volume step's `reconstruction` output: the form in which `StandardVolume` records it.
struct RecordedReconstruction: ReconstructionModel {
    private struct Output: Decodable {
        var reconstruction: Reconstruction
        var scaleThreshold: Double
    }

    let identity: ModelIdentity
    let scaleThreshold: Double
    let reconstruction: Reconstruction

    init?(_ output: VolumeModelOutput) throws {
        guard let model = output.models.first(where: { $0.role == .reconstruction }), let blob = output.blobs["reconstruction"] else { return nil }
        let recorded = try JSONDecoder().decode(Output.self, from: blob)
        (identity, scaleThreshold, reconstruction) = (model.identity, recorded.scaleThreshold, recorded.reconstruction)
    }

    func reconstruct(photo: Data, lens: LensParameters) -> Reconstruction { reconstruction }
}

/// The volume step's `completion` output.
struct RecordedCompletion: DepthCompletionModel {
    let identity: ModelIdentity
    let depth: DepthImage

    init?(_ output: VolumeModelOutput) throws {
        guard let model = output.models.first(where: { $0.role == .depthCompletion }), let blob = output.blobs["completion"] else { return nil }
        (identity, depth) = (model.identity, try JSONDecoder().decode(DepthImage.self, from: blob))
    }

    func complete(photo: Data, lens: LensParameters, depth: DepthMap) -> DepthImage { self.depth }
}
