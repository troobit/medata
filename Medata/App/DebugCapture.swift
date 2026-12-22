#if DEBUG
import Estimation
import Foundation
import Platform

/// What a Debug build's capture page works through when `MEDATA_CAPTURE` is set, so the UI tests
/// can meet each state of the page on the fixed frame. The models are still the build's own, which
/// are the stubs only under `MODEL_STUB`. The value is a comma-separated list of options:
/// `denied` (camera access is denied), `close` (the food is 20 cm away), `tilted` (the camera is
/// 10° from straight down), `no-models` (the build has no models), `slow` (the estimate takes three seconds longer),
/// `refuse-<reason>` (the volume step refuses with that `RefusalReason`), `fail` (the estimate
/// throws an error that names no kind) and `fail-memory` (one whose kind is `out of memory`).
/// Anything else, as `1`, asks for the fixed frame as it is.
nonisolated struct DebugCapture {
    private let options: Set<String>

    /// Nil unless the launch asked for it.
    init?() {
        guard let value = ProcessInfo.processInfo.environment["MEDATA_CAPTURE"] else { return nil }
        options = Set(value.split(separator: ",").map(String.init))
    }

    @MainActor
    func services(developerMode: DeveloperMode) -> CaptureServices {
        let (distance, tilt): (Double, Double) = (options.contains("close") ? 200 : 350, options.contains("tilted") ? 10 : 0)
        let step = Volume(
            refusal: options.lazy.compactMap { $0.hasPrefix("refuse-") ? RefusalReason(rawValue: String($0.dropFirst(7))) : nil }.first,
            failure: options.contains("fail-memory") ? .named : options.contains("fail") ? .unnamed : nil,
            slow: options.contains("slow")
        )
        var services = CaptureServices(
            models: options.contains("no-models") ? nil : AppModels.provider, foodDatabase: AppModels.foodDatabase, order: AppModels.estimateOrder,
            developerMode: developerMode, volume: { step.over(StandardVolume(models: $0, order: AppModels.estimateOrder)) },
            makeSource: { FixedFrameSource(distance: distance, tilt: tilt) }
        )
        services.camera = .fixed(!options.contains("denied"))
        return services
    }

    /// The standard volume step, made to refuse, fail or take longer.
    struct Volume: VolumeMeasuring {
        enum Failure {
            case named, unnamed
        }

        struct OutOfMemory: EstimateError {
            let kind = "out of memory"
        }

        struct Unnamed: Error {}

        var refusal: RefusalReason?
        var failure: Failure?
        var slow = false
        private var standard: (any VolumeMeasuring)?

        init(refusal: RefusalReason? = nil, failure: Failure? = nil, slow: Bool = false) {
            self.refusal = refusal
            self.failure = failure
            self.slow = slow
        }

        func over(_ standard: any VolumeMeasuring) -> Volume {
            var step = self
            step.standard = standard
            return step
        }

        func prepare(_ request: VolumeRequest) async throws -> VolumeModelOutput {
            if slow { try? await Task.sleep(for: .seconds(3)) }
            switch failure {
            case .named: throw OutOfMemory()
            case .unnamed: throw Unnamed()
            case nil: break
            }
            return try await standard?.prepare(request) ?? VolumeModelOutput()
        }

        func measure(_ request: VolumeRequest, _ models: VolumeModelOutput) -> VolumeResult {
            var result = standard?.measure(request, models) ?? VolumeResult(methods: [], chosen: nil, order: .default, refusal: .noSurface)
            if let refusal {
                result.refusal = refusal
                result.chosen = nil
            }
            return result
        }
    }
}
#endif
