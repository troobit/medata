import Foundation

/// Whether the camera's position is tracked (1.6): not yet established since the session started,
/// established, or lost after it was.
public enum Tracking: String, Sendable, Equatable {
    case initialising, normal, lost
}

/// What the live view reports at a moment, besides what the flow knows itself.
public struct LiveReadings: Sendable, Equatable {
    public var tracking: Tracking
    /// Millimetres from the camera to the food; nil where it cannot be measured.
    public var distance: Double?
    /// Degrees, as `Tilt.degrees` gives it.
    public var tilt: Double
    public var foodSeenAt: Date?
    public var cardSeenAt: Date?
    public var at: Date
    /// What the AR session reports; false under `Depth sensor off` (13.11).
    public var hasDepthSensor: Bool
    /// Developer mode is on and `Oblique tilt unlocked` is set (13.9).
    public var obliqueTiltUnlocked: Bool

    public init(
        tracking: Tracking, distance: Double?, tilt: Double, foodSeenAt: Date?, cardSeenAt: Date?, at: Date, hasDepthSensor: Bool,
        obliqueTiltUnlocked: Bool
    ) {
        self.tracking = tracking
        self.distance = distance
        self.tilt = tilt
        self.foodSeenAt = foodSeenAt
        self.cardSeenAt = cardSeenAt
        self.at = at
        self.hasDepthSensor = hasDepthSensor
        self.obliqueTiltUnlocked = obliqueTiltUnlocked
    }
}

/// The level's two states (1.3): within ±5° of the awaited photo's target, or beyond it. It gates nothing.
public enum Level: Sendable, Equatable {
    case onTarget, offTarget

    public static let tolerance = 5.0

    public init(tilt: Double, awaiting role: PhotoRole) {
        self = abs(tilt - Tilt.target(for: role)) <= Self.tolerance ? .onTarget : .offTarget
    }
}

/// The one status the live camera shows, by the priority of `capture.md` (1.6).
public enum CaptureStatus: Sendable, Equatable {
    /// Position tracking not yet established: `Initialising`.
    case initialising
    /// Position tracking lost: `hold steady`.
    case holdSteady
    /// A photo is being taken: `Capturing`.
    case capturing
    /// The disabled shutter was tapped: the condition's chip, for 1.5 seconds.
    case blocked(ShutterCondition)
    /// The oblique photo's tilt is off target: `Target 25°`.
    case offTarget
}

/// What the estimating state names while an estimate runs (2.5).
public enum EstimatingStep: String, Sendable, Equatable {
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

/// The on-device estimate at one of its steps, or a remote model's answer awaited (2.5, 12.7).
public enum EstimatingPhase: Sendable, Equatable {
    case device(EstimatingStep)
    case remote(tag: String)

    /// The line beneath `Estimating`.
    public var text: String {
        switch self {
        case .device(let step): step.rawValue
        case .remote(let tag): tag
        }
    }
}

/// The top-down photo of a 2-view capture, held while the oblique is awaited (2.4).
public struct HeldTop: Sendable, Equatable {
    public var attempt: UUID
    public var frame: CapturedFrame
    /// Position tracking was lost after it was taken (7.1).
    public var pairBroken: Bool
    /// The card the detector found in it, in its pixels (4.16).
    public var card: CardCorners?

    public init(attempt: UUID, frame: CapturedFrame, pairBroken: Bool, card: CardCorners? = nil) {
        self.attempt = attempt
        self.frame = frame
        self.pairBroken = pairBroken
        self.card = card
    }
}

/// A capture whose last photo's shutter has fired.
public struct Estimating: Sendable, Equatable {
    public var attempt: UUID
    /// In 2-view, the top-down photo; the oblique is then the photo awaited or taken.
    public var held: HeldTop?
    /// Read at the shutter tap (estimation design, Determinism).
    public var settings: CaptureSettings
    /// What the estimator was given; nil until the last photo arrives.
    public var input: CaptureInput?
    public var phase: EstimatingPhase
    /// The on-device outcome, kept while a remote answer is awaited.
    public var outcome: EstimateOutcome?
}

/// The capture surface as a state machine (estimation design, Shutter gate and capture flow). It
/// holds no timer and calls nothing: `handle` takes each transition synchronously and returns the
/// effects for the page to perform, so a second tap always meets the state the first one left.
public struct CaptureFlow: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        /// Camera access is denied (1.7).
        case denied
        /// The live camera, waiting for a photo; in 2-view the top-down once it is held (2.4).
        case live(awaiting: PhotoRole, held: HeldTop?)
        /// A photo that is not the capture's last is being taken.
        case taking(awaiting: PhotoRole, attempt: UUID, held: HeldTop?)
        /// From the tap on the last photo until the review or a refusal (2.5).
        case estimating(Estimating)
        /// The refusal overlay over `frame`, the photo it is about; a top-down photo `Retry` may keep (7.2, 7.3).
        case refused(Refusal, held: HeldTop?, frame: CapturedFrame?)
        /// The review, holding the draft unsaved (2.6, 9.6).
        case review(MealDraft)
    }

    public enum Event: Sendable {
        case accessChanged(granted: Bool)
        /// The path control, in the live camera (1.1).
        case pathChanged(CapturePath)
        /// The AR session started or restarted tracking (1.8).
        case sessionStarted(generation: Int)
        /// Position tracking stopped being established.
        case trackingLost
        /// `attempt` is a new identifier, used when the tap starts a capture; `userOrder` is the
        /// user's estimate order as stored at the tap (13.12).
        case shutterTapped(LiveReadings, attempt: UUID, userOrder: [MethodName]?)
        /// `card` is what the card detector found in the photo, which it runs in 2-view only (4.16).
        case photoTaken(CapturedFrame, card: CardCorners? = nil)
        /// The session could not give a photo; `kind` names why in at most three words.
        case photoFailed(kind: String?)
        case stageStarted(Stage, attempt: UUID)
        /// `remoteTag` is the selected model's tag where a remote request is on and possible (12.1).
        case estimateFinished(EstimateOutcome, attempt: UUID, remoteTag: String?)
        /// The draft the remote answer gives, or nil where it gives none (12.7, 12.8).
        case remoteFinished(MealDraft?, attempt: UUID)
        case closed, leftForeground
        case retry, cancel, useTwoView
        case retake, discard, recorded
    }

    public enum Effect: Sendable, Equatable {
        case logFired(attempt: UUID, role: PhotoRole)
        case logBlocked(ShutterCondition)
        /// A capture-stage refusal; the estimator logs its own (2.8).
        case logRefused(attempt: UUID, reason: RefusalReason)
        case takePhoto(PhotoRole)
        case startEstimate(CaptureInput)
        case startRemote(CaptureInput, EstimateOutcome, tag: String)
        case cancelEstimate
        case warningHaptic
        /// For `chipSeconds`.
        case showChip(ShutterCondition)
        case closeSurface
    }

    /// How long a blocked tap's chip shows (2.2).
    public static let chipSeconds: TimeInterval = 1.5
    /// The farthest an oblique photo may be from its target before it is refused (7.1).
    public static let obliqueRefusal = 30.0

    public private(set) var state: State = .live(awaiting: .topDown, held: nil)
    public private(set) var path: CapturePath
    /// The AR session's current generation; a held photo of an earlier one cannot be paired.
    public private(set) var sessionGeneration = 0

    public init(path: CapturePath) {
        self.path = path
    }

    // MARK: Reading the state

    /// The photo the live camera waits for, where the shutter shows.
    public var awaiting: PhotoRole? {
        switch state {
        case .live(let role, _), .taking(let role, _, _): role
        default: nil
        }
    }

    /// The capture surface holds work while an estimate runs or the review is open (platform 6.10, 9.6).
    public var holdsWork: Bool {
        switch state {
        case .estimating, .review: true
        default: false
        }
    }

    /// The gate's input for `readings` in the current state.
    public func gateInput(_ readings: LiveReadings) -> GateInput {
        let busy = switch state {
        case .taking, .estimating: true
        default: false
        }
        return GateInput(
            awaiting: awaiting ?? .topDown, path: path, trackingEstablished: readings.tracking == .normal, busy: busy,
            distance: readings.distance, tilt: readings.tilt, foodSeenAt: readings.foodSeenAt, cardSeenAt: readings.cardSeenAt,
            at: readings.at, hasDepthSensor: readings.hasDepthSensor, obliqueTiltUnlocked: readings.obliqueTiltUnlocked
        )
    }

    /// The one status the live camera shows, with `chip` the condition a tap is showing; nil where
    /// none applies or the live camera is not showing.
    public func status(_ readings: LiveReadings, chip: ShutterCondition?) -> CaptureStatus? {
        guard let awaiting else { return nil }
        switch readings.tracking {
        case .initialising: return .initialising
        case .lost: return .holdSteady
        case .normal: break
        }
        if case .taking = state { return .capturing }
        if let chip { return .blocked(chip) }
        if awaiting == .oblique, Level(tilt: readings.tilt, awaiting: .oblique) == .offTarget { return .offTarget }
        return nil
    }

    // MARK: Transitions

    public mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case .accessChanged(let granted):
            if !granted {
                state = .denied
            } else if state == .denied {
                state = .live(awaiting: .topDown, held: nil)
            }
        case .pathChanged(let path):
            guard case .live = state else { return [] }
            self.path = path
            state = .live(awaiting: .topDown, held: nil)
        case .sessionStarted(let generation):
            sessionGeneration = generation
            if case .live(.oblique, let held?) = state, held.frame.sessionGeneration != generation {
                state = .live(awaiting: .topDown, held: nil)
            }
        case .trackingLost:
            if case .live(.oblique, var held?) = state {
                held.pairBroken = true
                state = .live(awaiting: .oblique, held: held)
            }
        case .shutterTapped(let readings, let attempt, let userOrder):
            return tapped(readings, attempt: attempt, userOrder: userOrder)
        case .photoTaken(let frame, let card):
            return photoTaken(frame, card: card)
        case .photoFailed(let kind):
            if case .taking(let role, _, let held) = state {
                state = .live(awaiting: role, held: held)
            } else if case .estimating(let estimating) = state, estimating.input == nil {
                state = .refused(.error(kind: kind), held: nil, frame: nil)
            }
        case .stageStarted(let stage, let attempt):
            if var estimating = running(attempt), case .device = estimating.phase {
                estimating.phase = .device(EstimatingStep(stage))
                state = .estimating(estimating)
            }
        case .estimateFinished(let outcome, let attempt, let remoteTag):
            return estimateFinished(outcome, attempt: attempt, remoteTag: remoteTag)
        case .remoteFinished(let draft, let attempt):
            guard let estimating = running(attempt), case .remote = estimating.phase, let input = estimating.input,
                  let outcome = estimating.outcome
            else { return [] }
            state = draft.map { .review($0) } ?? settled(outcome, input: input)
        case .closed, .leftForeground:
            switch state {
            case .estimating:
                state = .live(awaiting: .topDown, held: nil)
                return [.cancelEstimate]
            case .live, .taking:
                state = .live(awaiting: .topDown, held: nil)
            case .denied, .refused, .review:
                break
            }
        case .retry:
            guard case .refused(let refusal, let held, _) = state else { return [] }
            if case .reason(let reason) = refusal, reason.retakes == .oblique, var held,
               held.frame.sessionGeneration == sessionGeneration {
                // The pair is judged again on the next oblique photo.
                held.pairBroken = false
                state = .live(awaiting: .oblique, held: held)
            } else {
                state = .live(awaiting: .topDown, held: nil)
            }
        case .cancel:
            guard case .refused = state else { return [] }
            state = .live(awaiting: .topDown, held: nil)
        case .useTwoView:
            guard case .refused = state, path == .oneView else { return [] }
            path = .twoView
            state = .live(awaiting: .topDown, held: nil)
        case .retake:
            guard case .review = state else { return [] }
            state = .live(awaiting: .topDown, held: nil)
        case .discard, .recorded:
            guard case .review = state else { return [] }
            return [.closeSurface]
        }
        return []
    }

    private mutating func tapped(_ readings: LiveReadings, attempt: UUID, userOrder: [MethodName]?) -> [Effect] {
        let held: HeldTop?
        switch state {
        case .live(_, let live): held = live
        case .taking: held = nil
        default: return []
        }
        if let first = ShutterGate.failing(gateInput(readings)).first {
            return [.warningHaptic, .showChip(first), .logBlocked(first)]
        }
        guard case .live(let role, _) = state else { return [] }
        let attempt = held?.attempt ?? attempt
        if path == .oneView || role == .oblique {
            let settings = CaptureSettings(
                path: path, hasDepthSensor: readings.hasDepthSensor, obliqueTiltUnlocked: readings.obliqueTiltUnlocked, userOrder: userOrder
            )
            state = .estimating(Estimating(attempt: attempt, held: held, settings: settings, input: nil, phase: .device(.findingFood), outcome: nil))
        } else {
            state = .taking(awaiting: role, attempt: attempt, held: held)
        }
        return [.logFired(attempt: attempt, role: role), .takePhoto(role)]
    }

    private mutating func photoTaken(_ frame: CapturedFrame, card: CardCorners?) -> [Effect] {
        switch state {
        case .taking(let role, let attempt, _) where frame.role == role:
            state = .live(awaiting: .oblique, held: HeldTop(attempt: attempt, frame: frame, pairBroken: false, card: card))
            return []
        case .estimating(var estimating) where estimating.input == nil:
            let awaited: PhotoRole = estimating.held == nil ? .topDown : .oblique
            guard frame.role == awaited else { return [] }
            let input: CaptureInput
            if let held = estimating.held {
                if let reason = Self.captureRefusal(top: held, oblique: frame) {
                    state = .refused(.reason(reason), held: held, frame: frame)
                    return [.logRefused(attempt: estimating.attempt, reason: reason)]
                }
                input = CaptureInput(
                    attempt: estimating.attempt, path: estimating.settings.path, top: held.frame, oblique: frame, card: held.card,
                    settings: estimating.settings
                )
            } else {
                input = CaptureInput(
                    attempt: estimating.attempt, path: estimating.settings.path, top: frame, oblique: nil, card: nil, settings: estimating.settings
                )
            }
            estimating.input = input
            state = .estimating(estimating)
            return [.startEstimate(input)]
        default:
            return []
        }
    }

    /// The refusals decided before the estimator runs, in the order of the table in section 7.
    private static func captureRefusal(top: HeldTop, oblique: CapturedFrame) -> RefusalReason? {
        if abs(Tilt.degrees(oblique.pose) - Tilt.target(for: .oblique)) > obliqueRefusal { return .tooTilted }
        if top.pairBroken || top.frame.sessionGeneration != oblique.sessionGeneration { return .trackingLost }
        return nil
    }

    private mutating func estimateFinished(_ outcome: EstimateOutcome, attempt: UUID, remoteTag: String?) -> [Effect] {
        guard var estimating = running(attempt), case .device = estimating.phase, let input = estimating.input else { return [] }
        let due: Bool = switch outcome {
        case .estimate: true
        case .refused(let reason, _): reason.allowsRemoteWithoutVolumes
        case .failed: false
        }
        if let remoteTag, due {
            estimating.phase = .remote(tag: remoteTag)
            estimating.outcome = outcome
            state = .estimating(estimating)
            return [.startRemote(input, outcome, tag: remoteTag)]
        }
        state = settled(outcome, input: input)
        return []
    }

    /// The review or the refusal an on-device outcome leads to.
    private func settled(_ outcome: EstimateOutcome, input: CaptureInput) -> State {
        switch outcome {
        case .estimate(let estimate): .review(MealDraft(input: input, estimate: estimate, corrections: [], remote: nil))
        case .refused(let reason, _): .refused(.reason(reason), held: nil, frame: input.top)
        case .failed(let kind): .refused(.error(kind: kind), held: nil, frame: input.top)
        }
    }

    /// The estimate in progress, where it is `attempt`'s and its last photo has arrived.
    private func running(_ attempt: UUID) -> Estimating? {
        guard case .estimating(let estimating) = state, estimating.attempt == attempt, estimating.input != nil else { return nil }
        return estimating
    }
}
