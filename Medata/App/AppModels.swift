import Estimation

/// The models the estimator runs (estimation design, Model sources). A `make debug-stub` build gives
/// every model as a stub. Any other build has no provider until the Core ML wrappers are built, and
/// the capture surface shows the `error` pair.
enum AppModels {
    static let provider: (any ModelProvider)? = {
        #if MODEL_STUB
        StubModels()
        #else
        nil
        #endif
    }()
}
