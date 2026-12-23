import Estimation
import Foundation
import Platform

/// What the capture page works through. Made once, in `MedataApp.init`.
struct CaptureServices {
    /// Nothing where the food database or a model failed its load checks.
    var estimator: Estimator?
    /// The bundled segmenter, which also runs on the live view.
    var segmenter: (any SegmenterModel)?
    /// What failed to load, in at most three words; the page then shows the `error` pair with the shutter disabled.
    var unavailable: String?
    var observers = AttemptObservers()
    var camera = CameraAccess.system
    var makeSource: () -> any FrameSource
    /// Finds the card in a frame: the system's rectangle detector.
    var findCard: LiveReader.CardFinder = CardDetector.detect
    var defaults = UserDefaults.standard
    var developerMode: DeveloperMode
    var log: Log

    /// Runs the load checks: the food database is for this build's food list, and each model the
    /// build carries loads. A build with no reconstruction model is not a failure.
    /// `volume` replaces the standard volume step.
    init(
        models: (any ModelProvider)?, foodDatabase: FoodDatabase?, order: EstimateOrder, developerMode: DeveloperMode,
        volume: ((any ModelProvider) -> any VolumeMeasuring)? = nil, log: Log = Log(category: "Capture"),
        makeSource: @escaping () -> any FrameSource
    ) {
        self.log = log
        self.developerMode = developerMode
        self.makeSource = makeSource
        switch Self.load(models, foodDatabase) {
        case .failure(let failure):
            unavailable = failure.kind
            log.error("capture.unavailable", .code(failure.kind))
        case .success(let (models, foodDatabase, segmenter)):
            self.segmenter = segmenter
            let volume = volume?(models) ?? StandardVolume(models: models, order: order, log: log)
            estimator = Estimator(models: models, foodDatabase: foodDatabase, order: order, volume: volume, log: log)
        }
    }

    private struct Unavailable: Error {
        let kind: String
    }

    private static func load(
        _ models: (any ModelProvider)?, _ foodDatabase: FoodDatabase?
    ) -> Result<(any ModelProvider, FoodDatabase, any SegmenterModel), Unavailable> {
        guard let foodDatabase else { return .failure(Unavailable(kind: "food database")) }
        guard let models else { return .failure(Unavailable(kind: "no models")) }
        guard let segmenter = try? models.segmenter() else { return .failure(Unavailable(kind: "segmenter")) }
        guard (try? models.depthCompletion()) != nil else { return .failure(Unavailable(kind: "depth completion")) }
        // A build with no reconstruction model gives none, which is not a failure; a throw is.
        do {
            _ = try models.reconstruction()
        } catch {
            return .failure(Unavailable(kind: "reconstruction"))
        }
        return .success((models, foodDatabase, segmenter))
    }
}

/// The capture settings kept in `UserDefaults` (estimation design, Settings).
nonisolated enum CaptureDefaults {
    static let path = "capturePath"
    static let obliqueTiltUnlocked = "obliqueTiltUnlocked"
    static let estimateOrder = "estimateOrder"
    static let depthSensorOff = "depthSensorOff"
}
