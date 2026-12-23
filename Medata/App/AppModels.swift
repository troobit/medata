import Estimation
import Foundation
import Platform

/// The models the estimator runs (estimation design, Model sources): a stub for every model in a
/// `make debug-stub` build, and otherwise the bundled ones. Where one the pipeline needs is absent
/// or fails its load checks there is no provider, and the capture surface shows `failure`.
enum AppModels {
    /// The provider, or the error that names what is wrong with the build's models. The reason is logged.
    static func load(bundle: Bundle = .main, log: Log = Log(category: "Capture")) -> Result<any ModelProvider, ModelLoadError> {
        #if MODEL_STUB
        return .success(StubModels())
        #else
        do {
            return .success(try BundledModels.load(from: bundle.resourceURL ?? bundle.bundleURL))
        } catch {
            log.error("model.refused", .code(error.role.rawValue), .named("reason", .code(error.reason.rawValue)))
            return .failure(error)
        }
        #endif
    }
}
