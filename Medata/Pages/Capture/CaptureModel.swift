import Estimation
import Foundation
import Platform
import RemoteEstimation
import SwiftUI

/// What the capture page estimates with, made once at launch (estimation tasks, 17.2).
struct CaptureServices {
    /// Nil where a model or the food database is absent or failed its load checks; the page
    /// then shows the `error` pair with `failure` and the shutter disabled (7.2).
    var estimator: Estimator?
    /// Why there is no estimator, in at most three words.
    let failure: String?
    var observers: AttemptObservers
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
    /// The models' licence records, for About (platform 8.4).
    var modelLicences: [LicenceRecord] {
        models?.licences ?? []
    }
    /// The camera, made each time the page opens.
    let makeSource: @MainActor () -> any FrameSource
    /// The bundled model list, the keys and the provider clients; nil where the list did not load.
    let remote: RemoteServices?
    /// The build's models, which `HostModels` wraps while `Model host` counts (15.3).
    let models: (any ModelProvider)?
    #if DEBUG
    /// Outcomes a UI test gives in place of the estimator's.
    var scripted: ScriptedEstimates?
    #endif

    /// Decodes the bundled `FoodDatabase.json` and `estimate-order.json` once and builds the
    /// estimator over the build's models. A Debug build given `MEDATA_ESTIMATE_ORDER` uses that order
    /// in place of the build's, so a UI test can place a remote entry.
    static func load(
        models: Result<any ModelProvider, ModelLoadError>, bundle: Bundle = .main, developerMode: DeveloperMode, remote: RemoteServices? = nil,
        log: Log = Log(category: "Capture")
    ) -> CaptureServices {
        let read = { (name: String) in bundle.url(forResource: name, withExtension: "json").flatMap { try? Data(contentsOf: $0) } }
        var order = EstimateOrder.load(read("estimate-order"), log: log)
        #if DEBUG
        if let json = ProcessInfo.processInfo.environment["MEDATA_ESTIMATE_ORDER"] {
            order = EstimateOrder.load(Data(json.utf8), log: log)
        }
        #endif
        let database = read("FoodDatabase")
        var estimator: Estimator?
        var failure: String?
        var foods: FoodDatabase?
        if let database {
            do {
                switch models {
                case .success(let models):
                    let made = try Estimator(models: models, foodDatabase: database, order: order, log: log)
                    estimator = made
                    foods = made.foodDatabase
                case .failure(let error):
                    foods = try FoodDatabase.load(database)
                    failure = error.kind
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
        let provider = try? models.get()
        var services = CaptureServices(
            estimator: estimator, failure: failure, observers: AttemptObservers([], log: log), foodDatabase: foods, order: order,
            developerMode: developerMode, makeSource: { Self.makeSource(segmenter: provider?.segmenter, developerMode: developerMode) }, remote: remote,
            models: provider
        )
        #if DEBUG
        services.scripted = ScriptedEstimates.fromEnvironment()
        #endif
        return services
    }

    /// The AR camera on a phone; on the simulator under `MODEL_STUB`, the fixed frame.
    private static func makeSource(segmenter: (any SegmenterModel)?, developerMode: DeveloperMode) -> any FrameSource {
        #if MODEL_STUB && targetEnvironment(simulator)
        FixedFrameSource.fromEnvironment(depthSensorOff: developerMode.isOn && UserDefaults.standard.bool(forKey: CaptureModel.depthSensorOffKey))
        #else
        CaptureSession(segmenter: segmenter, developerMode: developerMode)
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
    /// `Model host` and its address (15.2).
    static let modelHostKey = "modelHost.on"
    static let modelHostAddressKey = "modelHost.address"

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
    /// Remote estimation as it stood at the last shutter tap (12.1, 13.10).
    @ObservationIgnored private var remoteAtTap: RemoteSettings?
    /// The attempt's record, kept for the observers until its remote request has ended (12.9).
    @ObservationIgnored private var heldRecord: AttemptRecord?
    /// The model host's address as it stood at the last shutter tap, while `Model host` counts (15.2).
    @ObservationIgnored private var hostAtTap: String?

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
        remoteAtTap = services.remote?.settings(defaults)
        hostAtTap = Self.hostAddress(defaults, developerModeOn: services.developerMode.isOn)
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
        case .startRemote(let input, let outcome, _): startRemote(input, outcome)
        case .cancelEstimate:
            estimate?.cancel()
            estimate = nil
            heldRecord = nil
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
                case .refusedWithPartial(let reason):
                    run(input) { outcome, _ in
                        guard case .estimate(let estimate) = outcome else { return outcome }
                        return .refused(reason, partial: estimate)
                    }
                case nil: run(input)
                }
            }
            return
        }
        #endif
        run(input)
    }

    /// Runs the estimator off the main actor (14.1); each stage's start is handed back here. While
    /// `Model host` counts, the host is asked first and its answer stands in for the bundled models'
    /// (15.3). A Debug build's UI tests can have the outcome reshaped before it is shown.
    private func run(_ input: CaptureInput, reshape: (@Sendable (EstimateOutcome, FoodDatabase) -> EstimateOutcome)? = nil) {
        let attempt = input.attempt
        guard let estimator = services.estimator else {
            logFailed(services.failure)
            finished(.failed(kind: services.failure), record: nil, attempt: attempt)
            return
        }
        let host = hostAtTap.flatMap { address in services.models.map { (address: address, bundled: $0) } }
        let log = log
        // Detached so that no part of the pipeline runs on the main actor.
        estimate = Task.detached(priority: .userInitiated) { [weak self] in
            var estimator = estimator
            if let host {
                estimator = estimator.using(await HostModels.ask(input, address: host.address, bundled: host.bundled, log: log))
                guard !Task.isCancelled else { return }
            }
            let record = await estimator.run(input) { stage in
                Task { @MainActor in self?.send(.stageStarted(stage, attempt: attempt)) }
            }
            let outcome = reshape?(record.outcome, estimator.foodDatabase) ?? record.outcome
            await self?.finished(outcome, record: record, attempt: attempt)
        }
    }

    /// Shows the outcome where its attempt is still running, or sends the remote request that is due
    /// for it, then tells the observers once the result is on screen.
    private func finished(_ outcome: EstimateOutcome, record: AttemptRecord?, attempt: UUID) {
        guard case .estimating(let estimating) = flow.state, estimating.attempt == attempt else { return }
        estimate = nil
        heldRecord = record
        let remoteTag = remoteAtTap.flatMap { RemoteRunner.due(settings: $0, outcome: outcome) ? $0.model.tag : nil }
        send(.estimateFinished(outcome, attempt: attempt, remoteTag: remoteTag))
        if case .estimating = flow.state { return }
        tellObservers(remote: nil)
    }

    /// Sends the one request of the attempt, waits for it no longer than the timeout read at the tap,
    /// and applies or holds a valid answer as the estimate order says (12.1, 12.4, 12.7, 12.8). The
    /// key is read again here; with none the request is not sent.
    private func startRemote(_ input: CaptureInput, _ outcome: EstimateOutcome) {
        let attempt = input.attempt
        guard let remote = services.remote, let settings = remoteAtTap, let database = services.foodDatabase,
              let key = try? remote.credentials.get(settings.model.provider.credentialKey), !key.isEmpty
        else {
            remoteEnded(nil, draft: nil, attempt: attempt)
            return
        }
        let runner = RemoteRunner(estimating: remote.client(settings.model.provider, key), log: log)
        estimate = Task.detached(priority: .userInitiated) { [weak self] in
            guard let request = try? RemoteRequest.make(input, outcome, database: database) else {
                await self?.remoteEnded(nil, draft: nil, attempt: attempt)
                return
            }
            let result = await runner.run(request, to: settings.model, timeout: settings.timeout, attempt: attempt)
            let draft = MealDraft.afterRemote(
                input: input, outcome: outcome, answer: result.answer, record: result.record, at: .now, database: database
            )
            await self?.remoteEnded(result.record, draft: draft, attempt: attempt)
        }
    }

    /// Shows the review or the refusal the request leads to, where its attempt is still running, and
    /// keeps a refusal's reason for the Remote estimation screen (13.7).
    private func remoteEnded(_ record: RemoteRecord?, draft: MealDraft?, attempt: UUID) {
        guard case .estimating(let estimating) = flow.state, estimating.attempt == attempt else { return }
        estimate = nil
        if let record { RemoteServices.note(record, in: defaults) }
        send(.remoteFinished(draft, attempt: attempt))
        tellObservers(remote: record)
    }

    /// The attempt's record, with its remote request's where one was sent, once the result shows.
    private func tellObservers(remote: RemoteRecord?) {
        guard var record = heldRecord else { return }
        heldRecord = nil
        record.remote = remote
        let observers = services.observers
        Task.detached(priority: .utility) { observers.attemptFinished(record) }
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

    /// The model host's address where developer mode and `Model host` are both on and an address is
    /// set; nil otherwise, so the switch has no effect while developer mode is off (15.2).
    static func hostAddress(_ defaults: UserDefaults, developerModeOn: Bool) -> String? {
        guard developerModeOn, defaults.bool(forKey: modelHostKey) else { return nil }
        let address = defaults.string(forKey: modelHostAddressKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return address.isEmpty ? nil : address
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
