import Estimation

/// The models the app gives the estimation pipeline (estimation 15). A build with `MODEL_STUB`
/// (`make debug-stub`) gives a stub for every model. Any other build has no provider until the
/// Core ML wrappers exist, and the capture surface then shows the `error` pair.
enum AppModels {
    static var provider: (any ModelProvider)? {
        #if MODEL_STUB
        StubModels()
        #else
        nil
        #endif
    }
}
