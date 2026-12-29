import Foundation

/// The capture surface's state machine (estimation design, Shutter gate and capture flow). A value
/// type: `handle` takes every transition synchronously and returns what is to be done. It holds
/// no timers and calls nothing; the capture page performs the effects.
public struct CaptureFlow: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        /// Camera access is denied (1.7).
        case denied
        /// The camera, waiting for a photo; in 2-view with the top-down photo once it is held (2.4).
        case live(awaiting: PhotoRole, heldTop: CapturedFrame?)
        /// A photo that is not the capture's last is being taken.
        case taking(awaiting: PhotoRole, heldTop: CapturedFrame?)
        /// The capture's last photo was asked for. `input` is nothing until that photo arrives.
        case estimating(input: CaptureInput?, phase: Phase)
        case refused(Refusal, heldTop: CapturedFrame?)
        case review(MealDraft)
    }

    /// What the estimating state names beneath `Estimating` (2.5, 12.7).
    public enum Phase: Sendable, Equatable {
        case device(Step)
        /// A remote answer is awaited from the model with this tag.
        case remote(tag: String)

        public var stepText: String {
            switch self {
            case .device(let step): step.rawValue
            case .remote(let tag): tag
            }
        }
    }

    /// The on-device step in progress, as `capture.md` words it.
    public enum Step: String, Sendable, Equatable {
        case findingFood = "Finding food"
        case measuring = "Measuring"
        case workingOut = "Working out"

        public init(_ stage: Stage) {
            switch stage {
            case .segmentTop, .segmentOblique, .foods: self = .findingFood
            case .volumePrepare, .volumeMeasure: self = .measuring
            case .nutrients, .confidence: self = .workingOut
            }
        }
    }

    /// Whether the camera's position tracking has been established, and whether it holds.
    public enum Tracking: Sendable, Equatable {
        case initialising, established, lost
    }

    /// The one status the surface shows, in the priority of `capture.md` (1.6).
    public enum Status: Sendable, Equatable {
        case initialising, holdSteady, capturing
        case blocked(ShutterCondition)
        case target

        public var text: String {
            switch self {
            case .initialising: "Initialising"
            case .holdSteady: "hold steady"
            case .capturing: "Capturing"
            case .blocked(let condition): condition.chip
            case .target: "Target 25°"
            }
        }
    }

    /// A shutter tap, with everything that is read at it.
    public struct Tap: Sendable, Equatable {
        /// The live view as it stands. The flow sets `awaiting`, `path` and `busy` itself.
        public var gate: GateInput
        /// The settings read at the tap. The first tap of a capture sets them for the whole capture.
        public var settings: CaptureSettings
        /// The attempt's identity, where this tap starts a capture.
        public var attempt: UUID
        /// The selected remote model's tag, where a request is to follow the estimate: remote
        /// estimation is on and a key is stored for the model's provider (12.1). Otherwise nothing.
        public var remoteTag: String?

        public init(gate: GateInput, settings: CaptureSettings, attempt: UUID, remoteTag: String? = nil) {
            self.gate = gate
            self.settings = settings
            self.attempt = attempt
            self.remoteTag = remoteTag
        }
    }

    public enum Event: Sendable, Equatable {
        case cameraDenied, cameraGranted
        /// The path control, or Settings, chose a path.
        case pathChosen(CapturePath)
        case shutterTapped(Tap)
        /// `card` is the card found in the top-down frame of a 2-view capture (4.16).
        case photoTaken(CapturedFrame, card: CardCorners? = nil)
        /// The photo asked for could not be made.
        case photoFailed(kind: String?)
        case trackingLost
        case stageStarted(Stage)
        case estimateFinished(EstimateOutcome)
        /// The remote request ended. The draft is the meal to review: the on-device estimate with
        /// the answer applied or held, or the meal a valid answer made of a refusal or a failure.
        /// Nothing where either stands.
        case remoteFinished(MealDraft?)
        /// The camera stopped: the page closed, or the scene is no longer active (1.8).
        case cameraStopped
        case closed, leftForeground
        /// `sessionGeneration` is the camera session's as it stands.
        case retry(sessionGeneration: Int)
        case cancel, useTwoView
        case retake, discard, recorded
    }

    public enum Effect: Sendable, Equatable {
        case logFired(attempt: UUID, role: PhotoRole)
        case logBlocked(ShutterCondition)
        /// A refusal the flow itself decided, before the estimator ran.
        case logRefused(attempt: UUID, RefusalReason)
        /// A photo that could not be made, logged as the estimator logs a failure (7.2).
        case logFailed(attempt: UUID, kind: String?)
        case takePhoto(PhotoRole)
        case startEstimate(CaptureInput)
        case startRemote(CaptureInput, EstimateOutcome)
        case cancelEstimate
        case warningHaptic
        /// Shown for `chipSeconds`.
        case showChip(ShutterCondition)
        case closeSurface
    }

    /// How long a blocked tap's chip shows (2.2).
    public static let chipSeconds = 1.5
    /// How far the oblique photo's tilt may be from its target before the capture is refused, in degrees (7.1).
    public static let refusedTilt = 30.0

    public private(set) var state: State
    public private(set) var path: CapturePath

    /// What the first tap of the capture in progress read.
    private var attempt: UUID?
    private var settings: CaptureSettings?
    private var remoteTag: String?
    /// The top-down photo of a 2-view capture whose oblique photo was asked for.
    private var pendingTop: CapturedFrame?
    /// The card found in the top-down photo of the 2-view capture in progress.
    private var card: CardCorners?
    /// Tracking was lost between the two photos of a 2-view capture (7.1).
    private var pairBroken = false
    /// The on-device result while a remote answer is awaited.
    private var deviceOutcome: EstimateOutcome?

    public init(path: CapturePath) {
        self.path = path
        state = .live(awaiting: .topDown, heldTop: nil)
    }

    /// A photo is being taken or an estimate is running.
    public var busy: Bool {
        switch state {
        case .taking, .estimating: true
        case .denied, .live, .refused, .review: false
        }
    }

    /// The photo the surface is waiting for, while it shows the camera.
    public var awaiting: PhotoRole? {
        switch state {
        case .live(let awaiting, _), .taking(let awaiting, _): awaiting
        case .denied, .estimating, .refused, .review: nil
        }
    }

    /// The gate as the flow reads it: the live view's values with the flow's own photo, path and busy.
    public func gate(_ live: GateInput) -> GateInput {
        var gate = live
        gate.awaiting = awaiting ?? .topDown
        gate.path = path
        gate.busy = busy
        return gate
    }

    /// The one status to show, or nothing. `chip` is the blocked tap's chip while its 1.5 seconds run.
    public func status(tracking: Tracking, chip: ShutterCondition?, tilt: Double) -> Status? {
        guard let awaiting else { return nil }
        if tracking == .initialising { return .initialising }
        if tracking == .lost { return .holdSteady }
        if case .taking = state { return .capturing }
        if let chip { return .blocked(chip) }
        if awaiting == .oblique, !Level.onTarget(tilt: tilt, awaiting: .oblique) { return .target }
        return nil
    }

    public mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case .cameraDenied:
            let effects = abandon()
            state = .denied
            return effects
        case .cameraGranted:
            if state == .denied { reset() }
            return []
        case .pathChosen(let chosen):
            guard chosen != path, case .live = state else { return [] }
            path = chosen
            reset()
            return []
        case .shutterTapped(let tap):
            return shutterTapped(tap)
        case .photoTaken(let frame, let card):
            return photoTaken(frame, card: card)
        case .photoFailed(let kind):
            guard isAwaitingPhoto else { return [] }
            // A failed oblique photo keeps the top-down photo for Retry (7.3).
            state = .refused(.error(kind: kind), heldTop: pendingTop)
            return attempt.map { [.logFailed(attempt: $0, kind: kind)] } ?? []
        case .trackingLost:
            // From the top-down photo's tap until the oblique photo arrives.
            switch state {
            case .taking(.topDown, _), .live(.oblique, .some): pairBroken = true
            case .estimating(nil, _) where pendingTop != nil: pairBroken = true
            case .denied, .live, .taking, .estimating, .refused, .review: break
            }
            return []
        case .stageStarted(let stage):
            if case .estimating(let input, .device) = state { state = .estimating(input: input, phase: .device(Step(stage))) }
            return []
        case .estimateFinished(let outcome):
            return estimateFinished(outcome)
        case .remoteFinished(let draft):
            return remoteFinished(draft)
        case .cameraStopped:
            // A held top-down photo can no longer be paired, and a photo being taken does not come.
            // An estimate that has its photo needs no camera (1.8).
            switch state {
            case .live, .taking, .estimating(nil, _): reset()
            case .denied, .estimating, .refused, .review: break
            }
            return []
        case .closed:
            guard state != .denied else { return [] }
            return abandon()
        case .leftForeground:
            // A refusal and a review stay as they are (9.9).
            switch state {
            case .live, .taking, .estimating: return abandon()
            case .denied, .refused, .review: return []
            }
        case .retry(let sessionGeneration):
            guard case .refused(let refusal, let heldTop) = state else { return [] }
            // An error holds the top-down photo only when the oblique photo was the one that failed.
            let atOblique = if case .reason(let reason) = refusal { reason.retakes == .oblique } else { true }
            if atOblique, let heldTop, heldTop.sessionGeneration == sessionGeneration {
                pairBroken = false
                state = .live(awaiting: .oblique, heldTop: heldTop)
            } else {
                reset()
            }
            return []
        case .cancel:
            if case .refused = state { reset() }
            return []
        case .useTwoView:
            guard case .refused = state, path == .oneView else { return [] }
            path = .twoView
            reset()
            return []
        case .retake:
            if case .review = state { reset() }
            return []
        case .discard, .recorded:
            guard case .review = state else { return [] }
            reset()
            return [.closeSurface]
        }
    }

    // MARK: transitions

    private var isAwaitingPhoto: Bool {
        switch state {
        case .taking, .estimating(nil, _): true
        case .denied, .live, .estimating, .refused, .review: false
        }
    }

    /// The live camera at the top-down photo, with nothing held.
    private mutating func reset() {
        state = .live(awaiting: .topDown, heldTop: nil)
        attempt = nil
        settings = nil
        remoteTag = nil
        pendingTop = nil
        card = nil
        pairBroken = false
        deviceOutcome = nil
    }

    /// Drops the capture in progress (2.7).
    private mutating func abandon() -> [Effect] {
        let effects: [Effect] = if case .estimating = state { [.cancelEstimate] } else { [] }
        reset()
        return effects
    }

    private mutating func shutterTapped(_ tap: Tap) -> [Effect] {
        let heldTop: CapturedFrame?
        let awaiting: PhotoRole
        switch state {
        case .live(let role, let held), .taking(let role, let held): (awaiting, heldTop) = (role, held)
        case .denied, .estimating, .refused, .review: return []
        }
        if let first = ShutterGate.failing(gate(tap.gate)).first {
            return [.warningHaptic, .showChip(first), .logBlocked(first)]
        }
        // The gate is empty, so the state is `live`.
        if awaiting == .topDown {
            attempt = tap.attempt
            settings = tap.settings
            settings?.path = path
            remoteTag = tap.remoteTag
        }
        let fired = Effect.logFired(attempt: attempt ?? tap.attempt, role: awaiting)
        if path == .twoView, awaiting == .topDown {
            state = .taking(awaiting: .topDown, heldTop: nil)
        } else {
            // The capture's last photo: the estimating state shows at once (14.1).
            pendingTop = heldTop
            state = .estimating(input: nil, phase: .device(.findingFood))
        }
        return [fired, .takePhoto(awaiting)]
    }

    private mutating func photoTaken(_ frame: CapturedFrame, card found: CardCorners?) -> [Effect] {
        switch state {
        case .taking(.topDown, _):
            var top = frame
            top.role = .topDown
            card = found
            state = .live(awaiting: .oblique, heldTop: top)
            return []
        case .estimating(nil, let phase):
            guard let attempt, let settings else { return [] }
            var last = frame
            guard let top = pendingTop else {
                last.role = .topDown
                let input = CaptureInput(attempt: attempt, path: path, top: last, oblique: nil, card: nil, settings: settings)
                state = .estimating(input: input, phase: phase)
                return [.startEstimate(input)]
            }
            last.role = .oblique
            // Capture-stage refusals, decided before the estimator runs (7.1).
            var reason: RefusalReason?
            if abs(Tilt.degrees(last.pose) - PhotoRole.oblique.targetTilt) > Self.refusedTilt {
                reason = .tooTilted
            } else if pairBroken || top.sessionGeneration != last.sessionGeneration {
                reason = .trackingLost
            }
            if let reason {
                state = .refused(.reason(reason), heldTop: top)
                return [.logRefused(attempt: attempt, reason)]
            }
            let input = CaptureInput(attempt: attempt, path: path, top: top, oblique: last, card: card, settings: settings)
            state = .estimating(input: input, phase: phase)
            return [.startEstimate(input)]
        case .denied, .live, .taking, .estimating, .refused, .review:
            return []
        }
    }

    private mutating func estimateFinished(_ outcome: EstimateOutcome) -> [Effect] {
        guard case .estimating(.some(let input), .device) = state else { return [] }
        if let remoteTag, outcome.allowsRemote {
            deviceOutcome = outcome
            state = .estimating(input: input, phase: .remote(tag: remoteTag))
            return [.startRemote(input, outcome)]
        }
        show(outcome, input)
        return []
    }

    private mutating func remoteFinished(_ draft: MealDraft?) -> [Effect] {
        guard case .estimating(.some(let input), .remote) = state, let deviceOutcome else { return [] }
        if let draft {
            state = .review(draft)
        } else {
            show(deviceOutcome, input)
        }
        return []
    }

    /// The on-device result: the review, or the refusal.
    private mutating func show(_ outcome: EstimateOutcome, _ input: CaptureInput) {
        switch outcome {
        case .estimate(let estimate): state = .review(MealDraft(estimate: estimate, input: input))
        case .refused(let reason, _): state = .refused(.reason(reason), heldTop: nil)
        case .failed(let kind, _): state = .refused(.error(kind: kind), heldTop: nil)
        }
    }
}
