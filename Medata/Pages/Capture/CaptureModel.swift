import Estimation
import Foundation
import Observation
import Platform
import Training
import UIKit

/// The capture page's state: the flow, what the live view reads, and the work the flow asks for
/// (estimation design, Capture surface). One lives for the app's life, so a capture closed
/// part-way leaves the live camera at the next opening (2.7).
@Observable final class CaptureModel {
    /// Whether the source runs. `starting` lasts from the call to its start until that returns.
    enum CameraState {
        case stopped, starting, running
    }

    /// A photo as the estimating and refused states show it, frozen.
    struct Frozen: Identifiable {
        let id: PhotoRole
        let image: UIImage
    }

    private(set) var flow: CaptureFlow
    /// In degrees from straight down.
    private(set) var tilt = 0.0
    /// From the awaited photo's target, for the level (1.3).
    private(set) var deviation = Tilt.Deviation(across: 0, along: 0)
    /// To the food, in millimetres.
    private(set) var distance: Double?
    private(set) var tracking = CaptureFlow.Tracking.initialising
    /// The blocked tap's chip, for its 1.5 seconds.
    private(set) var chip: ShutterCondition?
    private(set) var frozen: [Frozen] = []
    /// The top-down photo of a 2-view capture while the oblique is awaited (2.4).
    private(set) var heldTop: Frozen?
    /// Off whenever the page appears (1.2).
    private(set) var torchOn = false
    /// The source, once the page has appeared.
    private(set) var source: (any FrameSource)?
    /// The estimation-log entry of the attempt last finished, made while developer mode is on, for `Record` (training 12.2).
    private(set) var logEntry: EstimationLogEntry?
    private(set) var cameraState = CameraState.stopped
    /// Closes the capture surface. Set by the page.
    @ObservationIgnored var close: () -> Void = {}

    let services: CaptureServices
    @ObservationIgnored private let reader: LiveReader
    /// Observed, so a sighting redraws the shutter: the live segmenter and the card detector run
    /// only while the flow is `live`, and on returning to it these are older than the gate allows.
    private var foodSeenAt: Date?
    private var cardSeenAt: Date?
    /// The live segmenter's last run threw, as one whose weights are damaged does (Q67).
    private var segmenterFailed = false
    @ObservationIgnored private var presented = false
    /// Not until the page says so: a link can present it before the scene is active (1.9).
    @ObservationIgnored private var active = false
    /// Camera access is granted. The flow is `live` before it is answered, so it cannot say.
    @ObservationIgnored private var granted = false
    /// Counts the starts asked for, so one that returns after another was asked for is not taken for it.
    @ObservationIgnored private var starts = 0
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var estimating: Task<Void, Never>?
    @ObservationIgnored private var hidingChip: Task<Void, Never>?
    /// What else the tap that began the capture in progress read: the remote settings with the key, and the model host's address.
    @ObservationIgnored private var remoteAtTap: RemoteEstimationStore.AtTap?
    @ObservationIgnored private var hostAtTap: String?
    /// The attempt a remote answer is awaited for.
    @ObservationIgnored private var awaitingRemote: AttemptRecord?
    /// Counts the photos asked for, so one that arrives for a capture since dropped is not taken for the next.
    @ObservationIgnored private var photosAsked = 0

    init(services: CaptureServices) {
        self.services = services
        reader = LiveReader(segmenter: services.segmenter, findCard: services.findCard, log: services.log)
        flow = CaptureFlow(path: Self.storedPath(services.defaults))
    }

    private static func storedPath(_ defaults: UserDefaults) -> CapturePath {
        defaults.string(forKey: CaptureDefaults.path).flatMap(CapturePath.init) ?? .oneView
    }

    // MARK: what the page shows

    var path: CapturePath { flow.path }

    var status: CaptureFlow.Status? {
        flow.status(tracking: tracking, chip: chip, tilt: tilt)
    }

    /// The `error` pair over the camera: from opening, where the food database or a model failed its
    /// load checks, and for as long as the segmenter throws on the live view.
    var unavailable: Refusal? {
        (services.unavailable ?? (segmenterFailed ? "segmenter" : nil)).map { .error(kind: $0) }
    }

    /// Whether every condition of the shutter holds (2.1).
    var shutterEnabled: Bool {
        flow.awaiting != nil && unavailable == nil && ShutterGate.failing(flow.gate(liveGate(at: .now))).isEmpty
    }

    /// An estimate is in progress or a review is open, so a link waits for the surface to close (platform 6.10).
    var holdsWork: Bool {
        switch flow.state {
        case .estimating, .review: true
        case .denied, .live, .taking, .refused: false
        }
    }

    /// The screen does not lock by itself while an estimate is running, on the phone or by a remote model (2.9).
    var keepsScreenOn: Bool {
        if case .estimating = flow.state { true } else { false }
    }

    // MARK: the page's life

    /// The page appeared: the torch is off, the stored path is taken, and the camera runs once access
    /// is given and the scene is active. Returns once the start it asked for has returned.
    func appeared() async {
        presented = true
        torchOn = false
        let source = source ?? services.makeSource()
        self.source = source
        source.setTorch(false)
        send(.pathChosen(Self.storedPath(services.defaults)))
        // Asked when the page first appears (platform 3.4).
        granted = services.camera.state() == .granted ? true : await services.camera.request()
        guard presented else { return }
        send(granted ? .cameraGranted : .cameraDenied)
        await run()?.value
    }

    /// The surface began to close.
    func closed() {
        presented = false
        stop()
        send(.closed)
    }

    /// The scene became active, or stopped being so. The camera pauses in the same turn, and what
    /// needs it is dropped; an estimate goes on (1.8).
    func sceneActive(_ isActive: Bool) {
        active = isActive
        if isActive {
            run()
        } else {
            stop()
            send(.cameraStopped)
        }
    }

    /// The app left the foreground: an estimate is abandoned (2.7).
    func leftForeground() {
        send(.leftForeground)
    }

    /// Starts the source while the page is presented, the scene is active and access is granted, at
    /// whichever comes last. Gives the start's own task, where one was asked for.
    @discardableResult private func run() -> Task<Void, Never>? {
        guard presented, active, granted, cameraState == .stopped, let source else { return nil }
        cameraState = .starting
        tracking = .initialising
        distance = nil
        foodSeenAt = nil
        cardSeenAt = nil
        segmenterFailed = false
        read(source)
        starts += 1
        let start = starts
        return Task {
            await source.start()
            if cameraState == .stopped {
                // The page closed or the scene left while the source was starting.
                source.pause()
            } else if start == starts {
                cameraState = .running
                if torchOn { source.setTorch(true) }
            }
        }
    }

    /// Reads the source's frames, for as long as it lives.
    private func read(_ source: any FrameSource) {
        if reading == nil {
            let (frames, reader) = (source.frames, reader)
            reading = Task { [weak self] in
                for await frame in frames {
                    guard let reading = await reader.ingest(
                        frame, wantsFood: self?.wantsFood ?? false, wantsCard: self?.wantsCard ?? false,
                        target: (self?.flow.awaiting ?? .topDown).targetTilt
                    ) else { continue }
                    self?.take(reading)
                }
            }
        }
    }

    private func stop() {
        guard cameraState != .stopped else { return }
        cameraState = .stopped
        source?.pause()
        Task { [reader] in await reader.forget() }
    }

    private func take(_ reading: LiveReading) {
        guard cameraState == .running, reading.sessionGeneration == source?.sessionGeneration else { return }
        tilt = reading.tilt
        deviation = reading.deviation
        distance = reading.distance
        foodSeenAt = reading.foodSeenAt
        cardSeenAt = reading.cardSeenAt
        if reading.segmenterFailed, !segmenterFailed { services.log.error("capture.unavailable", .code("segmenter")) }
        segmenterFailed = reading.segmenterFailed
        if reading.tracking {
            tracking = .established
        } else if tracking != .initialising {
            if tracking == .established { send(.trackingLost) }
            tracking = .lost
        }
    }

    // MARK: the controls

    func choose(_ path: CapturePath) {
        send(.pathChosen(path))
    }

    func setTorch(_ isOn: Bool) {
        torchOn = isOn
        source?.setTorch(isOn)
    }

    func shutterTapped() {
        // The last attempt's, which a refusal made before the estimator runs is not about.
        if !flow.busy { logEntry = nil }
        // The capture's first tap sets these for the whole of it.
        if flow.awaiting == .topDown, !flow.busy {
            remoteAtTap = services.remote.atTap()
            hostAtTap = modelHostNow()
        }
        send(.shutterTapped(CaptureFlow.Tap(
            gate: liveGate(at: .now), settings: settingsNow(), attempt: UUID(), remoteTag: remoteAtTap?.settings.model.tag
        )))
    }

    /// The model host's address, while developer mode and `Model host` are both on (15.2).
    func modelHostNow() -> String? {
        guard services.developerMode.isOn, services.defaults.bool(forKey: CaptureDefaults.modelHostOn) else { return nil }
        return services.defaults.string(forKey: CaptureDefaults.modelHostAddress).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The settings as stored at this moment. Read at the shutter tap, so a change in Settings
    /// applies from the next capture (13.12).
    func settingsNow() -> CaptureSettings {
        CaptureSettings(
            path: flow.path, hasDepthSensor: source?.hasDepthSensor ?? false, obliqueTiltUnlocked: obliqueTiltUnlocked,
            estimateOrder: services.defaults.stringArray(forKey: CaptureDefaults.estimateOrder)?.map(MethodName.init(rawValue:))
        )
    }

    func retry() {
        send(.retry(sessionGeneration: source?.sessionGeneration ?? 0))
    }

    /// The live segmenter runs while the flow is `live`, and not beside a photo or an estimate.
    private var wantsFood: Bool {
        if case .live = flow.state { true } else { false }
    }

    /// Whether the card detector runs on the live view: only on a phone with no depth sensor, in
    /// 2-view, while the top-down photo is awaited, where the shutter waits for a card (2.1).
    private var wantsCard: Bool {
        flow.path == .twoView && flow.awaiting == .topDown && source?.hasDepthSensor == false
    }

    private var obliqueTiltUnlocked: Bool {
        services.developerMode.isOn && services.defaults.bool(forKey: CaptureDefaults.obliqueTiltUnlocked)
    }

    /// The live view as the gate reads it. The flow sets the awaited photo, the path and `busy`.
    private func liveGate(at now: Date) -> GateInput {
        GateInput(
            awaiting: .topDown, path: flow.path, trackingEstablished: tracking == .established, busy: false, distance: distance,
            tilt: tilt, foodSeenAt: foodSeenAt, cardSeenAt: cardSeenAt, at: now, hasDepthSensor: source?.hasDepthSensor ?? false,
            obliqueTiltUnlocked: obliqueTiltUnlocked
        )
    }

    // MARK: the flow

    func send(_ event: CaptureFlow.Event) {
        let path = flow.path
        let effects = flow.handle(event)
        // The path control and `2-view` on a refusal write the setting; nothing else does (1.1).
        if flow.path != path {
            services.defaults.set(flow.path.rawValue, forKey: CaptureDefaults.path)
        }
        freeze(after: event)
        effects.forEach(perform)
    }

    /// Keeps the photos the estimating and refused states show.
    private func freeze(after event: CaptureFlow.Event) {
        switch flow.state {
        case .live(_, let held), .taking(_, let held):
            frozen = []
            if held == nil {
                heldTop = nil
            } else if heldTop == nil {
                heldTop = held.flatMap(Self.frozen)
            }
        case .estimating(.some(let input), _):
            if frozen.isEmpty { frozen = [input.top, input.oblique].compactMap { $0 }.compactMap(Self.frozen) }
        case .refused(_, let held):
            // A refusal made before any estimate: the held photo and the one that just arrived, if any.
            if frozen.isEmpty {
                let last: CapturedFrame? = if case .photoTaken(let frame, _) = event { frame } else { nil }
                frozen = [held, last].compactMap { $0 }.compactMap(Self.frozen)
            }
        case .estimating:
            frozen = []
        case .denied, .review:
            frozen = []
            heldTop = nil
        }
    }

    private static func frozen(_ frame: CapturedFrame) -> Frozen? {
        guard let image = UIImage(data: frame.photo)?.cgImage else { return nil }
        return Frozen(id: frame.role, image: UIImage(cgImage: image, scale: 1, orientation: .init(frame.displayOrientation)))
    }

    private func perform(_ effect: CaptureFlow.Effect) {
        let log = services.log
        switch effect {
        case .logFired(let attempt, let role):
            log.info("shutter.fired", .id(attempt), .code(role.rawValue))
        case .logBlocked(let condition):
            log.info("shutter.blocked", .code(condition.rawValue))
        case .logRefused(let attempt, let reason):
            log.info("estimate.refused", .id(attempt), .code(reason.rawValue))
        case .logFailed(let attempt, let kind):
            log.error("estimate.failed", .id(attempt), .code(kind ?? "none"))
        case .takePhoto(let role):
            takePhoto(role)
        case .startEstimate(let input):
            estimate(input)
        case .startRemote(let input, let outcome):
            askRemote(input, outcome)
        case .cancelEstimate:
            estimating?.cancel()
            estimating = nil
            awaitingRemote = nil
        case .warningHaptic:
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .showChip(let condition):
            chip = condition
            hidingChip?.cancel()
            hidingChip = Task { [weak self] in
                try? await Task.sleep(for: .seconds(CaptureFlow.chipSeconds))
                if !Task.isCancelled { self?.chip = nil }
            }
        case .closeSurface:
            close()
        }
    }

    private func takePhoto(_ role: PhotoRole) {
        photosAsked += 1
        let (asked, twoView) = (photosAsked, flow.path == .twoView)
        Task { [reader] in
            do {
                let photo = try await reader.photo(role, twoView: twoView)
                if asked == photosAsked { send(.photoTaken(photo.frame, card: photo.card)) }
            } catch {
                if asked == photosAsked { send(.photoFailed(kind: (error as? any EstimateError)?.kind)) }
            }
        }
    }

    private func estimate(_ input: CaptureInput) {
        guard let estimator = services.estimator else {
            send(.estimateFinished(.failed(kind: services.unavailable, partial: nil)))
            return
        }
        let (host, hostEstimator, observers, log) = (hostAtTap, services.hostEstimator, services.observers, services.log)
        estimating = Task { [weak self] in
            // Before a model host or a model is asked, so that the input is kept if one ends the app (training 11.8).
            await observers.attemptStarted(input, context: estimator.context)
            var estimator = estimator
            if let host, let hostEstimator { estimator = await hostEstimator(input, host) }
            let record = await Self.run(estimator, input, log: log) { stage in
                observers.started(stage.rawValue, attempt: input.attempt)
                Task { @MainActor in self?.stageStarted(stage, of: input.attempt) }
            }
            guard !Task.isCancelled, let self else {
                observers.attemptCancelled(attempt: input.attempt)
                return
            }
            awaitingRemote = record
            send(.estimateFinished(record.outcome))
            // Told once the result is on screen, which is after any remote answer.
            if case .estimating = flow.state { return }
            finished(record)
        }
    }

    /// Sends the attempt's one request, then shows its answer applied or held, or the on-device
    /// result where there is no valid answer (12.4, 12.7, 12.8).
    private func askRemote(_ input: CaptureInput, _ outcome: EstimateOutcome) {
        guard let remote = remoteAtTap, let record = awaitingRemote, let foods = services.foodDatabase else {
            send(.remoteFinished(nil))
            return
        }
        let runner = RemoteRunner(client: services.remoteClient(remote.settings.model.provider, remote.key), log: services.log)
        let observers = services.observers
        estimating = Task { [weak self] in
            observers.started("remote", attempt: input.attempt)
            let result = await runner.run(record, settings: remote.settings, database: foods)
            guard !Task.isCancelled, let self else {
                observers.attemptCancelled(attempt: input.attempt)
                return
            }
            if let result { services.remote.finished(result.record) }
            send(.remoteFinished(result?.draft(for: input, outcome, database: foods)))
            var record = record
            record.remote = result?.record
            finished(record)
        }
    }

    private func finished(_ record: AttemptRecord) {
        awaitingRemote = nil
        logEntry = services.developerMode.isOn ? EstimationLogEntry(attempt: record, remote: RemoteSummary(record), bundle: .pending) : nil
        services.observers.attemptFinished(record)
    }

    /// The review or the refusal has come up. Logged beside training's `bundle.started` (training 11.5),
    /// and so with developer mode on, and only for a result the estimator gave.
    func resultShown(log: Log = Log(category: "training")) {
        if let logEntry { log.info("result.shown", .id(logEntry.attempt)) }
    }

    private func stageStarted(_ stage: Stage, of attempt: UUID) {
        if case .estimating(.some(let input), _) = flow.state, input.attempt == attempt {
            send(.stageStarted(stage))
        }
    }

    /// The estimate, off the main actor, and the least memory left to the app while it ran,
    /// logged once at its end (14.4) and kept in the record.
    @concurrent nonisolated private static func run(
        _ estimator: Estimator, _ input: CaptureInput, log: Log, onStage: @escaping @Sendable (Stage) -> Void
    ) async -> AttemptRecord {
        let memory = LeastMemory()
        var record = await memory.during { await estimator.run(input, onStage: onStage) }
        log.info("estimate.memory", .id(input.attempt), .named("bytes", .count(memory.bytes ?? 0)))
        record.leastMemory = memory.bytes
        return record
    }
}
