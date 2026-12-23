import CoreML
import Foundation
import Platform

/// The models a build carries, each checked against its contract (estimation design, Model sources).
/// A build may carry no reconstruction model; any other model absent, and any present that fails its
/// checks, is a `ModelLoadError`, which the capture surface shows with the shutter disabled.
public struct BundledModels: ModelProvider {
    public let segmenter: any SegmenterModel
    public let depthCompletion: any DepthCompletionModel
    public let reconstruction: (any ReconstructionModel)?
    public let licences: [LicenceRecord]

    /// The models Xcode compiled into `directory`, the app's resources.
    public static func load(from directory: URL) throws(ModelLoadError) -> BundledModels {
        try make { role throws(ModelLoadError) in
            let url = directory.appending(path: "\(role.fileName).mlmodelc")
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            do {
                return try CoreMLFile(url: url) {
                    switch role {
                    case .segmenter: CoreMLSegmenter.configuration
                    case .reconstruction: CoreMLReconstruction.configuration
                    case .depthCompletion: CoreMLDepthCompletion.configuration
                    }
                }
            } catch {
                throw ModelLoadError(role: role, reason: .unreadable)
            }
        }
    }

    /// The models over `file`, which gives a model's file, or nil where the build has none.
    static func make(_ file: (ModelRole) throws(ModelLoadError) -> CoreMLFile?) throws(ModelLoadError) -> BundledModels {
        guard let segmenterFile = try file(.segmenter) else { throw ModelLoadError(role: .segmenter, reason: .missing) }
        let segmenter = try CoreMLSegmenter(segmenterFile)
        guard let completionFile = try file(.depthCompletion) else { throw ModelLoadError(role: .depthCompletion, reason: .missing) }
        let completion = try CoreMLDepthCompletion(completionFile)
        var licences = [segmenter.licence, completion.licence]
        var reconstruction: CoreMLReconstruction?
        if let reconstructionFile = try file(.reconstruction) {
            let made = try CoreMLReconstruction(reconstructionFile)
            reconstruction = made
            licences.append(made.licence)
        }
        return BundledModels(segmenter: segmenter, depthCompletion: completion, reconstruction: reconstruction, licences: licences)
    }
}

extension ModelRole {
    /// The model's name in `Medata/Resources`, without its extension.
    fileprivate var fileName: String {
        switch self {
        case .segmenter: "Segmenter"
        case .reconstruction: "Reconstruction"
        case .depthCompletion: "DepthCompletion"
        }
    }
}
