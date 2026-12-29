import Estimation
import Foundation
import Platform

/// The models and data files the app gives the estimation pipeline (estimation 15). A build with
/// `MODEL_STUB` (`make debug-stub`) gives a stub for every model; any other build gives the
/// bundled models, whose load checks the capture surface runs.
enum AppModels {
    /// Made once, so the live view and every capture share the one segmenter. Making it reads each
    /// file's description; weights load at a model's first prediction.
    static let provider: (any ModelProvider)? = {
        #if MODEL_STUB
        StubModels()
        #else
        BundledModels(bundle: .main, foodDatabaseFoodList: foodDatabase?.foodListVersion)
        #endif
    }()

    /// The build's estimate order (estimation 4.18), decoded once, at launch. A build that ships no
    /// `estimate-order.json`, as the first does, takes the default order for every path.
    static let estimateOrder = EstimateOrder.bundled(
        Bundle.main.url(forResource: "estimate-order", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    )

    /// The bundled food database (estimation 5.3), decoded once, at launch. Nothing where the file
    /// is absent or is for another food list.
    static let foodDatabase: FoodDatabase? = Bundle.main.url(forResource: "FoodDatabase", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap { try? FoodDatabase.load($0) }

    /// The remote models the build offers (estimation 13.4), decoded once, at launch, with the user's settings and keys.
    static let remote = RemoteEstimationStore(
        models: Bundle.main.url(forResource: "remote-models", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }.flatMap { try? RemoteModelList($0) } ?? RemoteModelList(models: []),
        credentials: credentials
    )

    private static var credentials: any CredentialStore {
        #if DEBUG
        if let debug = DebugCapture() { return debug.credentials }
        #endif
        return Credentials()
    }

    /// What the capture page works through: the estimator over the build's models and data, and
    /// the camera. The simulator has no AR camera, so a Debug build there takes its frames from one
    /// stored frame and asks for no camera access.
    static func capture(developerMode: DeveloperMode) -> CaptureServices {
        #if DEBUG
        let debug = DebugCapture()
        let stored = debug?.stored
        if let debug, stored == nil { return debug.services(developerMode: developerMode) }
        #endif
        var services = CaptureServices(models: provider, foodDatabase: foodDatabase, order: estimateOrder, developerMode: developerMode, remote: remote) {
            let session = CaptureSession { developerMode.isOn && UserDefaults.standard.bool(forKey: CaptureDefaults.depthSensorOff) }
            #if DEBUG
            if let stored { session.replaceFrames(with: stored) }
            #endif
            return session
        }
        #if DEBUG
        if let stored, debug?.hasNoCamera == true, let image = stored.image() {
            services.camera = .fixed(true)
            services.makeSource = { FixedFrameSource(stored: stored.frame, image: image) }
            return services
        }
        #if targetEnvironment(simulator)
        services.camera = .fixed(true)
        services.makeSource = { FixedFrameSource() }
        #endif
        #endif
        return services
    }
}
