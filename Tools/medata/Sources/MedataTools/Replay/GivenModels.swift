import CoreML
import Estimation
import Foundation

/// The models a command is given in place of those a bundle names: one for each role, or none.
struct GivenModels: Sendable {
    var segmenter: (any SegmenterModel)?
    var reconstruction: (any ReconstructionModel)?
    var depthCompletion: (any DepthCompletionModel)?

    func identity(of role: ModelRole) -> ModelIdentity? {
        switch role {
        case .segmenter: segmenter?.identity
        case .reconstruction: reconstruction?.identity
        case .depthCompletion: depthCompletion?.identity
        }
    }
}

extension GivenModels {
    /// From model files, by the wrappers and with the load checks of the app. They are compiled
    /// into `folder`, which has to stay for as long as the models are used.
    ///
    /// The checks read no weights, so each file is loaded whole here once: a file that cannot be
    /// is found before a capture is run, and refused by its name. Each runs on the compute units
    /// the app runs it on, or on `units`.
    init(
        segmenter: URL?, reconstruction: URL?, depthCompletion: URL?, compiledIn folder: URL, units: MLComputeUnits? = nil
    ) async throws(Refusal) {
        let files = [(segmenter, ModelRole.segmenter), (reconstruction, .reconstruction), (depthCompletion, .depthCompletion)]
        var compiled: [URL?] = []
        for (file, role) in files {
            guard let file else {
                compiled.append(nil)
                continue
            }
            do {
                let made = try await MLModel.compileModel(at: file)
                let place = folder.appending(path: "\(compiled.count).mlmodelc", directoryHint: .isDirectory)
                try FileManager.default.moveItem(at: made, to: place)
                let configuration = MLModelConfiguration()
                configuration.computeUnits = units ?? role.units
                _ = try await MLModel.load(contentsOf: place, configuration: configuration)
                compiled.append(place)
            } catch {
                throw Self.refusal(file, error)
            }
        }
        let models = BundledModels(
            segmenter: compiled[0], reconstruction: compiled[1], depthCompletion: compiled[2], foodDatabaseFoodList: nil
        ) { file, configuration in
            if let units { configuration.computeUnits = units }
            return try BundledModels.loadFile(file, configuration)
        }
        /// Nothing where no file is given; the error of a file that fails its load checks names the file.
        func model<Model>(_ file: URL?, _ make: () throws -> Model?) throws(Refusal) -> Model? {
            guard let file else { return nil }
            do { return try make() } catch { throw Self.refusal(file, error) }
        }
        self.segmenter = try model(segmenter) { try models.segmenter() }
        self.reconstruction = try model(reconstruction) { try models.reconstruction() }
        self.depthCompletion = try model(depthCompletion) { try models.depthCompletion() }
    }

    private static func refusal(_ file: URL, _ error: any Error) -> Refusal {
        Refusal("\(file.lastPathComponent) cannot be loaded: \(error)")
    }
}

extension ModelRole {
    /// The compute units the app runs the model on.
    var units: MLComputeUnits {
        switch self {
        case .segmenter: CoreMLSegmenter.configuration.computeUnits
        case .reconstruction: CoreMLReconstruction.configuration.computeUnits
        case .depthCompletion: CoreMLDepthCompletion.configuration.computeUnits
        }
    }

    /// The model's file in a build's resources or a run's `export/`; nothing where the folder has none.
    func file(in folder: URL) -> URL? {
        let name = switch self {
        case .segmenter: "Segmenter"
        case .reconstruction: "Reconstruction"
        case .depthCompletion: "DepthCompletion"
        }
        let file = folder.appending(path: "\(name).mlpackage")
        return file.isThere ? file : nil
    }
}

extension Datasets {
    /// What the app bundles, in the checkout the tool is built from.
    static let resources = tools.appending(path: "../Medata/Resources").standardized
}
