import Estimation
import Foundation
import Platform
import SwiftUI

/// What the capture page estimates with, made once at launch (estimation tasks, 17.2).
struct CaptureServices {
    /// Nil where the build has no models, or the food database failed its load checks; the page
    /// then shows the `error` pair with `failure` and the shutter disabled (7.2).
    let estimator: Estimator?
    /// Why there is no estimator, in at most three words.
    let failure: String?
    let observers: AttemptObservers
    /// The bundled food database, decoded once; nil where it failed its load checks. Meal detail and
    /// the meal store fold corrections with it.
    let foodDatabase: FoodDatabase?
    /// The build's `estimate-order.json`, or the default order; Settings › Capture lists its methods.
    let order: EstimateOrder
    /// What `Oblique tilt unlocked` and `Depth sensor off` count only while on (13.9, 13.11).
    let developerMode: DeveloperMode
    /// The food database's licence records, for About (platform 8.2).
    var foodDatabaseLicences: [LicenceRecord] {
        foodDatabase?.licence ?? []
    }
    /// The camera, made each time the page opens.
    let makeSource: @MainActor () -> any FrameSource
    #if DEBUG
    /// Outcomes a UI test gives in place of the estimator's.
    var scripted: ScriptedEstimates?
    #endif

    /// Decodes the bundled `FoodDatabase.json` and `estimate-order.json` once and builds the
    /// estimator over the build's models.
    static func load(
        models: (any ModelProvider)?, bundle: Bundle = .main, developerMode: DeveloperMode, log: Log = Log(category: "Capture")
    ) -> CaptureServices {
        let read = { (name: String) in bundle.url(forResource: name, withExtension: "json").flatMap { try? Data(contentsOf: $0) } }
        let order = EstimateOrder.load(read("estimate-order"), log: log)
        let database = read("FoodDatabase")
        var estimator: Estimator?
        var failure: String?
        var foods: FoodDatabase?
        if let database {
            do {
                if let models {
                    let made = try Estimator(models: models, foodDatabase: database, order: order, log: log)
                    estimator = made
                    foods = made.foodDatabase
                } else {
                    foods = try FoodDatabase.load(database)
                    failure = "no models"
                }
            } catch {
                failure = "food database invalid"
            }
        } else {
            failure = "no food database"
        }
        if let failure {
            log.error("estimator.unavailable", .code(failure.replacingOccurrences(of: " ", with: "_")))
        }
        var services = CaptureServices(
            estimator: estimator, failure: failure, observers: AttemptObservers([], log: log), foodDatabase: foods, order: order,
            developerMode: developerMode, makeSource: { Self.makeSource(developerMode: developerMode) }
        )
        #if DEBUG
        services.scripted = ScriptedEstimates.fromEnvironment()
        #endif
        return services
    }

    /// The AR camera on a phone; on the simulator under `MODEL_STUB`, the fixed frame.
    private static func makeSource(developerMode: DeveloperMode) -> any FrameSource {
        #if MODEL_STUB && targetEnvironment(simulator)
        FixedFrameSource.fromEnvironment(depthSensorOff: developerMode.isOn && UserDefaults.standard.bool(forKey: CaptureModel.depthSensorOffKey))
        #else
        CaptureSession(segmenter: AppModels.provider?.segmenter, developerMode: developerMode)
        #endif
    }
}

/// The capture page's state: the flow, the live readings and the view state around them. It
/// performs the flow's effects (estimation design, Capture surface).
@MainActor @Observable final class CaptureModel {
    /// Where the path is kept between launches (1.1); Settings › Capture binds the same key.
    static let pathKey = "capturePath"
    /// The user's estimate order, a list of method names, absent until they rearrange it (13.12).
    static let orderKey = "estimateOrder"
    /// The developer switches (13.9, 13.11).
    static let obliqueTiltKey = "obliqueTiltUnlocked"
    static let depthSensorOffKey = "depthSensorOff"

    private(set) var flow: CaptureFlow
    /// The newest live readings; nil while the camera is not running.
    private(set) var readings: LiveReadings?
    /// The condition a blocked tap is showing, for 1.5 seconds (2.2).
    private(set) var chip: ShutterCondition?
    /// Off whenever the page appears (1.2).
    private(set) var torchOn = false
    /// Raised by each blocked tap, for the warning haptic.
    private(set) var warnings = 0
    /// Raised when the surface is to close.
    private(set) var closings = 0
    private(set) var access: PermissionState = .undetermined
    let source: any FrameSource
    @ObservationIgnored private let services: CaptureServices
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let log: Log
    @ObservationIgnored private var showing = false
    @ObservationIgnored private var active = true
    @ObservationIgnored private var estimate: Task<Void, Never>?
    @ObservationIgnored private var chipTimer: Task<Void, Never>?

    init(services: CaptureServices, source: any FrameSource, defaults: UserDefaults = .standard, log: Log = Log(category: "Capture")) {
        let path = defaults.string(forKey: Self.pathKey).flatMap(CapturePath.init) ?? .oneView
        self.services = services
        self.source = source
        self.defaults = defaults
        self.log = log
        flow = CaptureFlow(path: path)
        source.onReadings = { [weak self] in self?.received($0) }
    }

    /// Whether the estimator could not be built, so the page shows the `error` pair with
    /// `failure` and the shutter disabled (7.2).
    var unavailable: Bool {
        services.estimator == nil
    }

    var failure: String? {
        services.failure
    }

    /// The one status the live camera shows (1.6).
    var status: CaptureStatus? {
        flow.status(readings ?? noReadings, chip: chip)
    }

    /// Whether the gate lets the shutter fire now (2.1). The shutter still takes a tap while it fails,
    /// to show the chip.
    var shutterReady: Bool {
        guard let readings else { return false }
        return ShutterGate.failing(flow.gateInput(readings)).isEmpty
    }

    // MARK: The page's life (1.2, 1.7, 1.8)

    func appeared() async {
        showing = true
        setTorch(false)
        updateSession()
        await checkAccess()
    }

    func disappeared() {
        showing = false
        updateSession()
        send(.closed)
    }

    /// The camera stops in the same turn that sees the scene leave `active`, and starts again in the
    /// turn that sees it return; leaving the foreground also abandons an estimate and drops a held
    /// photo (1.8, 2.7). Access is checked again on return, as it may have changed in Settings.
    func sceneChanged(to phase: ScenePhase) {
        active = phase == .active
        updateSession()
        if phase == .background { send(.leftForeground) }
        if phase == .active { Task { await checkAccess() } }
    }

    private func checkAccess() async {
        access = await source.requestAccess()
        send(.accessChanged(granted: access == .granted))
        updateSession()
    }

    /// Runs the camera while the page shows, the scene is active and access is granted, and only then.
    private func updateSession() {
        let runs = showing && active && access == .granted
        if runs, !source.isRunning {
            source.start()
            send(.sessionStarted(generation: source.generation))
        } else if !runs, source.isRunning {
            source.pause()
            readings = nil
        }
    }

    private func received(_ new: LiveReadings) {
        guard source.isRunning else { return }
        if readings?.tracking == .normal, new.tracking == .lost { send(.trackingLost) }
        var new = new
        new.obliqueTiltUnlocked = obliqueTiltUnlocked
        readings = new
    }

    // MARK: Controls

    func shutterTapped() {
        var current = readings ?? noReadings
        current.at = .now
        current.obliqueTiltUnlocked = obliqueTiltUnlocked
        send(.shutterTapped(current, attempt: UUID(), userOrder: userOrder))
    }

    func choosePath(_ path: CapturePath) {
        send(.pathChanged(path))
    }

    func setTorch(_ on: Bool) {
        torchOn = on
        source.setTorch(on)
    }

    // MARK: The flow's effects

    func send(_ event: CaptureFlow.Event) {
        let path = flow.path
        let effects = flow.handle(event)
        if flow.path != path { defaults.set(flow.path.rawValue, forKey: Self.pathKey) }
        source.segmentsLive = if case .live = flow.state { true } else { false }
        // The card is looked for live only where the gate asks for one (design, The card).
        let awaitsTop = if case .live(.topDown, _) = flow.state { true } else { false }
        source.detectsCards = awaitsTop && flow.path == .twoView && !source.hasDepthSensor
        for effect in effects {
            perform(effect)
        }
    }

    private func perform(_ effect: CaptureFlow.Effect) {
        switch effect {
        case .logFired(let attempt, let role): log.info("shutter.fired", .id(attempt), .code(role.rawValue))
        case .logBlocked(let condition): log.info("shutter.blocked", .code(condition.rawValue))
        case .logRefused(let attempt, let reason): log.info("estimate.refused", .id(attempt), .code(reason.rawValue))
        case .takePhoto(let role): take(role)
        case .startEstimate(let input): start(input)
        // Remote estimation comes with its own task; until then no request is made.
        case .startRemote(let input, _, _): send(.remoteFinished(nil, attempt: input.attempt))
        case .cancelEstimate:
            estimate?.cancel()
            estimate = nil
        case .warningHaptic: warnings += 1
        case .showChip(let condition): show(condition)
        case .closeSurface: closings += 1
        }
    }

    /// In 2-view the detector runs on both photos: the top-down's card goes into the capture, and the
    /// oblique is blanked over any it finds and over the held top-down's card (4.16).
    private func take(_ role: PhotoRole) {
        let top: HeldTop? = if case .estimating(let estimating) = flow.state { estimating.held } else { nil }
        let findsCard = flow.path == .twoView
        Task {
            do {
                let photo = try await source.takePhoto(role, findsCard: findsCard, top: top)
                send(.photoTaken(photo.frame, card: photo.card))
            } catch {
                let kind = (error as? any EstimateError)?.kind
                send(.photoFailed(kind: kind))
                if case .refused(.error, _, _) = flow.state { logFailed(kind) }
            }
        }
    }

    private func start(_ input: CaptureInput) {
        let attempt = input.attempt
        #if DEBUG
        if let scripted = services.scripted {
            estimate = Task {
                let next = await scripted.next()
                guard !Task.isCancelled else { return }
                switch next {
                case .outcome(let outcome): finished(outcome, record: nil, attempt: attempt)
                case .reshaped(let meal): run(input) { meal.reshape($0, database: $1) }
                case nil: run(input)
                }
            }
            return
        }
        #endif
        run(input)
    }

    /// Runs the estimator off the main actor (14.1); each stage's start is handed back here. A Debug
    /// build's UI tests can have the outcome reshaped before it is shown.
    private func run(_ input: CaptureInput, reshape: (@Sendable (EstimateOutcome, FoodDatabase) -> EstimateOutcome)? = nil) {
        let attempt = input.attempt
        guard let estimator = services.estimator else {
            logFailed(services.failure)
            finished(.failed(kind: services.failure), record: nil, attempt: attempt)
            return
        }
        // Detached so that no part of the pipeline runs on the main actor.
        estimate = Task.detached(priority: .userInitiated) { [weak self] in
            let record = await estimator.run(input) { stage in
                Task { @MainActor in self?.send(.stageStarted(stage, attempt: attempt)) }
            }
            let outcome = reshape?(record.outcome, estimator.foodDatabase) ?? record.outcome
            await self?.finished(outcome, record: record, attempt: attempt)
        }
    }

    /// Shows the outcome where its attempt is still running, then tells the observers.
    private func finished(_ outcome: EstimateOutcome, record: AttemptRecord?, attempt: UUID) {
        guard case .estimating(let estimating) = flow.state, estimating.attempt == attempt else { return }
        estimate = nil
        send(.estimateFinished(outcome, attempt: attempt, remoteTag: nil))
        if let record {
            let observers = services.observers
            Task.detached(priority: .utility) { observers.attemptFinished(record) }
        }
    }

    /// The estimator logs its own failures; this is for those that happen before it runs.
    private func logFailed(_ kind: String?) {
        if let kind {
            log.info("estimate.failed", .code(kind.replacingOccurrences(of: " ", with: "_")))
        } else {
            log.info("estimate.failed")
        }
    }

    private func show(_ condition: ShutterCondition) {
        chip = condition
        chipTimer?.cancel()
        chipTimer = Task {
            try? await Task.sleep(for: .seconds(CaptureFlow.chipSeconds))
            if !Task.isCancelled { chip = nil }
        }
    }

    /// What the gate sees before the camera's first readings: tracking not yet established.
    private var noReadings: LiveReadings {
        LiveReadings(
            tracking: .initialising, distance: nil, tilt: 0, foodSeenAt: nil, cardSeenAt: nil, at: .now, hasDepthSensor: source.hasDepthSensor,
            obliqueTiltUnlocked: obliqueTiltUnlocked
        )
    }

    /// `Oblique tilt unlocked`, which counts only while developer mode is on (13.9).
    private var obliqueTiltUnlocked: Bool {
        services.developerMode.isOn && defaults.bool(forKey: Self.obliqueTiltKey)
    }

    /// The user's estimate order, read at each shutter tap so a change applies from the next capture
    /// (13.12); nil while they have not set one.
    private var userOrder: [MethodName]? {
        defaults.stringArray(forKey: Self.orderKey).map { $0.map { MethodName($0) } }
    }
}
