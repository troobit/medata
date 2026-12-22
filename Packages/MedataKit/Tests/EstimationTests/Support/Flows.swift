import Foundation
@testable import Estimation

/// Values for the shutter gate's and the capture flow's tests. Nothing here decodes a photo, so a
/// frame's photo is a few bytes.
enum Flows {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let attempt = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    static let otherAttempt = UUID(uuidString: "00000000-0000-0000-0000-0000000000B2")!

    /// A gate input every condition passes: tracking, idle, 35 cm away, food and a card seen just now,
    /// and the tilt of the awaited photo's target.
    static func passing(_ awaiting: PhotoRole = .topDown, path: CapturePath = .oneView, hasDepthSensor: Bool = true) -> GateInput {
        GateInput(
            awaiting: awaiting, path: path, trackingEstablished: true, busy: false, distance: 350, tilt: Tilt.target(for: awaiting),
            foodSeenAt: now, cardSeenAt: now, at: now, hasDepthSensor: hasDepthSensor, obliqueTiltUnlocked: false
        )
    }

    /// Live readings the gate passes for either photo, unless `tilt` is given.
    static func readings(
        tracking: Tracking = .normal, distance: Double? = 350, tilt: Double = 0, foodSeenAt: Date? = now, cardSeenAt: Date? = now,
        hasDepthSensor: Bool = true, obliqueTiltUnlocked: Bool = false
    ) -> LiveReadings {
        LiveReadings(
            tracking: tracking, distance: distance, tilt: tilt, foodSeenAt: foodSeenAt, cardSeenAt: cardSeenAt, at: now,
            hasDepthSensor: hasDepthSensor, obliqueTiltUnlocked: obliqueTiltUnlocked
        )
    }

    /// Readings for the oblique photo, on target.
    static let oblique = readings(tilt: 25)

    /// A photo as the session gives it.
    static func frame(_ role: PhotoRole, generation: Int = 1, tilt: Double? = nil) -> CapturedFrame {
        let size = PixelSize(width: 4, height: 3)
        return CapturedFrame(
            role: role, takenAt: now, photo: Data([UInt8(role == .topDown ? 1 : 2)]), size: size,
            lens: LensParameters(fx: 4, fy: 4, cx: 2, cy: 1.5, size: size), pose: Poses.tilted(tilt ?? Tilt.target(for: role)),
            depth: nil, sessionGeneration: generation, displayOrientation: .right
        )
    }

    static func tap(_ readings: LiveReadings = readings(), attempt: UUID = attempt) -> CaptureFlow.Event {
        .shutterTapped(readings, attempt: attempt, userOrder: nil)
    }

    /// A 1-view flow waiting for its estimate, the top-down photo taken.
    static func estimatingOneView() -> CaptureFlow {
        var flow = CaptureFlow(path: .oneView)
        _ = flow.handle(.sessionStarted(generation: 1))
        _ = flow.handle(tap())
        _ = flow.handle(.photoTaken(frame(.topDown)))
        return flow
    }

    /// A 2-view flow holding its top-down photo and waiting for the oblique.
    static func holdingTop(generation: Int = 1) -> CaptureFlow {
        var flow = CaptureFlow(path: .twoView)
        _ = flow.handle(.sessionStarted(generation: generation))
        _ = flow.handle(tap())
        _ = flow.handle(.photoTaken(frame(.topDown, generation: generation)))
        return flow
    }

    /// A 2-view flow whose oblique shutter has fired, waiting for the photo.
    static func takingOblique(generation: Int = 1) -> CaptureFlow {
        var flow = holdingTop(generation: generation)
        _ = flow.handle(tap(oblique))
        return flow
    }

    /// An estimate of one food.
    static let estimate = Estimates.make([(classIndex: 0, volume: 200)])

    /// The input the estimator was given, in a flow estimating it.
    static func input(of flow: CaptureFlow) -> CaptureInput? {
        guard case .estimating(let estimating) = flow.state else { return nil }
        return estimating.input
    }

    /// The held top-down photo, in whatever state holds one.
    static func held(in flow: CaptureFlow) -> HeldTop? {
        switch flow.state {
        case .live(_, let held), .taking(_, _, let held), .refused(_, let held, _): held
        case .estimating(let estimating): estimating.held
        case .denied, .review: nil
        }
    }

    /// Whether the flow shows the live camera waiting for `role`, holding nothing.
    static func isLive(_ flow: CaptureFlow, awaiting role: PhotoRole = .topDown, holding: Bool = false) -> Bool {
        guard case .live(let awaiting, let held) = flow.state else { return false }
        return awaiting == role && (held != nil) == holding
    }
}
