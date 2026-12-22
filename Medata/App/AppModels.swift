import Estimation
import Foundation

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

    /// The build's estimate order (estimation 4.18), decoded once, at launch. A build that ships no
    /// `estimate-order.json`, as the first does, takes the default order for every path.
    static let estimateOrder = EstimateOrder.bundled(
        Bundle.main.url(forResource: "estimate-order", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    )
}
