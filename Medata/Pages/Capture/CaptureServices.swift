import Estimation
import Foundation
import Platform
import RemoteEstimation

/// What the capture page works through. Made once, in `AppData.init`.
struct CaptureServices {
    /// Nothing where the food database or a model failed its load checks.
    var estimator: Estimator?
    /// The estimator over the models a Mac at the address gives for the capture, with the build's
    /// behind them (15.2). Nothing where `estimator` is.
    var hostEstimator: (@Sendable (CaptureInput, String) async -> Estimator)?
    /// What a remote meal's rows are worked out from; nothing where it failed its load check.
    var foodDatabase: FoodDatabase?
    /// The bundled segmenter, which also runs on the live view.
    var segmenter: (any SegmenterModel)?
    /// What failed to load, in at most three words; the page then shows the `error` pair with the shutter disabled.
    var unavailable: String?
    /// The licence records the build's models carry, read at the load checks, for About (platform 8.4).
    var modelLicences: [LicenceRecord] = []
    var observers = AttemptObservers()
    var camera = CameraAccess.system
    var makeSource: () -> any FrameSource
    /// Finds the card in a frame: the system's rectangle detector.
    var findCard: LiveReader.CardFinder = CardDetector.detect
    let defaults: UserDefaults
    /// The remote settings and keys.
    var remote: RemoteEstimationStore
    /// What carries a request to a provider with the user's key.
    var remoteClient: (RemoteProvider, String) -> any RemoteEstimating = { ProviderClient(provider: $0, key: $1) }
    var developerMode: DeveloperMode
    var log: Log

    /// Runs the load checks: the food database is for this build's food list, and each model the
    /// build carries is one its wrapper can use. They read each model file's description and no
    /// weights, which load at the model's first prediction. A build that lacks either shape model is
    /// not a failure.
    /// Every estimator made here, those over a model host's answer included, shares one `ModelWait`,
    /// and `volume`, which replaces the standard volume step, is given it to pass on (14.8).
    /// With no remote models given, no request is sent.
    init(
        models: (any ModelProvider)?, foodDatabase: FoodDatabase?, order: EstimateOrder, developerMode: DeveloperMode,
        remote: RemoteEstimationStore = RemoteEstimationStore(models: RemoteModelList(models: [])), volume: (@Sendable (any ModelProvider, ModelWait) -> any VolumeMeasuring)? = nil, defaults: UserDefaults = .standard, log: Log = Log(category: "Capture"),
        makeSource: @escaping () -> any FrameSource
    ) {
        self.log = log
        self.remote = remote
        self.developerMode = developerMode
        self.makeSource = makeSource
        self.defaults = defaults
        switch Self.load(models, foodDatabase) {
        case .failure(let failure):
            unavailable = failure.kind
            log.error("capture.unavailable", .code(failure.kind))
        case .success(let (models, foodDatabase, segmenter, licences)):
            self.segmenter = segmenter
            self.foodDatabase = foodDatabase
            modelLicences = licences
            let wait = ModelWait { @MainActor in Self.modelLimit(developerMode, defaults) }
            let estimator = { @Sendable (models: any ModelProvider) in
                let volume = volume?(models, wait) ?? StandardVolume(models: models, order: order, wait: wait, log: log)
                return Estimator(models: models, foodDatabase: foodDatabase, order: order, volume: volume, wait: wait, log: log)
            }
            self.estimator = estimator(models)
            hostEstimator = { input, address in
                estimator(await HostModels.asked(for: input, at: address, bundled: models, log: log))
            }
        }
    }

    /// The longest a run of a model is waited for: the `Model wait` set, while developer mode is on (13.13, 14.7).
    static func modelLimit(_ developerMode: DeveloperMode, _ defaults: UserDefaults) -> Duration {
        let seconds = defaults.integer(forKey: CaptureDefaults.modelWait)
        return developerMode.isOn && seconds > 0 ? .seconds(seconds) : ModelWait.standard
    }

    private struct Unavailable: Error {
        let kind: String
    }

    private static func load(
        _ models: (any ModelProvider)?, _ foodDatabase: FoodDatabase?
    ) -> Result<(any ModelProvider, FoodDatabase, any SegmenterModel, [LicenceRecord]), Unavailable> {
        guard let foodDatabase else { return .failure(Unavailable(kind: "food database")) }
        guard let models else { return .failure(Unavailable(kind: "no models")) }
        guard let segmenter = try? models.segmenter() else { return .failure(Unavailable(kind: "segmenter")) }
        // A shape model the build does not carry is none, which is not a failure; a throw is.
        let completionLicence: LicenceRecord?
        do {
            completionLicence = try models.depthCompletion()?.licence
        } catch {
            return .failure(Unavailable(kind: "depth completion"))
        }
        let reconstructionLicence: LicenceRecord?
        do {
            reconstructionLicence = try models.reconstruction()?.licence
        } catch {
            return .failure(Unavailable(kind: "reconstruction"))
        }
        let licences = [segmenter.licence, reconstructionLicence, completionLicence].compactMap(\.self)
        return .success((models, foodDatabase, segmenter, licences))
    }
}

/// The capture settings kept in `UserDefaults` (estimation design, Settings).
nonisolated enum CaptureDefaults {
    static let path = "capturePath"
    static let obliqueTiltUnlocked = "obliqueTiltUnlocked"
    static let estimateOrder = "estimateOrder"
    static let depthSensorOff = "depthSensorOff"
    /// In seconds.
    static let modelWait = "modelWait"
    static let modelHostOn = "modelHost.on"
    static let modelHostAddress = "modelHost.address"
}
