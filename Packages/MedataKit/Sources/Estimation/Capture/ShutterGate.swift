import Foundation

extension PhotoRole {
    /// The tilt the photo is taken at, in degrees: straight down, or 25° from it.
    public var targetTilt: Double {
        self == .topDown ? 0 : 25
    }
}

/// What the shutter gate reads, as the live view stands when the shutter is tapped.
public struct GateInput: Sendable, Equatable {
    public var awaiting: PhotoRole
    public var path: CapturePath
    public var trackingEstablished: Bool
    /// A photo is being taken or an estimate is running.
    public var busy: Bool
    /// To the food, in millimetres; nothing while it cannot be measured.
    public var distance: Double?
    /// In degrees.
    public var tilt: Double
    public var foodSeenAt: Date?
    public var cardSeenAt: Date?
    public var at: Date
    public var hasDepthSensor: Bool
    /// `DeveloperMode.isOn` and the stored switch, combined by the capture page (13.9).
    public var obliqueTiltUnlocked: Bool

    public init(
        awaiting: PhotoRole, path: CapturePath, trackingEstablished: Bool, busy: Bool, distance: Double?, tilt: Double,
        foodSeenAt: Date?, cardSeenAt: Date?, at: Date, hasDepthSensor: Bool, obliqueTiltUnlocked: Bool
    ) {
        self.awaiting = awaiting
        self.path = path
        self.trackingEstablished = trackingEstablished
        self.busy = busy
        self.distance = distance
        self.tilt = tilt
        self.foodSeenAt = foodSeenAt
        self.cardSeenAt = cardSeenAt
        self.at = at
        self.hasDepthSensor = hasDepthSensor
        self.obliqueTiltUnlocked = obliqueTiltUnlocked
    }
}

/// A condition of the shutter that does not hold (2.1). The raw value is the log line's `code`.
public enum ShutterCondition: String, Sendable, CaseIterable {
    case tracking, busy, tooClose, tooFar, noFood, tilt, noCard

    /// The chip a tap on the disabled shutter shows (`capture.md`, Blocked-shutter chips).
    public var chip: String {
        switch self {
        case .tracking: "hold steady"
        case .busy: "wait"
        case .tooClose: "too close"
        case .tooFar: "too far"
        case .noFood: "No food in view"
        case .tilt: "Target 25°"
        case .noCard: "No card in view"
        }
    }
}

/// The conditions of the shutter (estimation 2.1). The shutter is enabled while none fails.
public enum ShutterGate {
    /// The food's distance, in millimetres.
    public static let distance = 250.0...500.0
    /// How far the oblique photo's tilt may be from its target, in degrees.
    public static let obliqueTilt = 15.0
    /// How long ago food, or a card, may last have been seen in the live view, in seconds.
    public static let seenWithin = 0.75

    /// The failing conditions, in the order of the table of section 2. The first names the chip (2.2).
    /// The tilt of the top-down photo gates nothing.
    public static func failing(_ input: GateInput) -> [ShutterCondition] {
        var failing: [ShutterCondition] = []
        if !input.trackingEstablished { failing.append(.tracking) }
        if input.busy { failing.append(.busy) }
        // A distance that cannot be measured is beyond reach.
        if let distance = input.distance, distance <= Self.distance.upperBound {
            if distance < Self.distance.lowerBound { failing.append(.tooClose) }
        } else {
            failing.append(.tooFar)
        }
        func seen(_ at: Date?) -> Bool {
            at.map { input.at.timeIntervalSince($0) <= seenWithin } ?? false
        }
        switch input.awaiting {
        case .topDown:
            if !seen(input.foodSeenAt) { failing.append(.noFood) }
            if input.path == .twoView, !input.hasDepthSensor, !seen(input.cardSeenAt) { failing.append(.noCard) }
        case .oblique:
            if !input.obliqueTiltUnlocked, abs(input.tilt - PhotoRole.oblique.targetTilt) > obliqueTilt { failing.append(.tilt) }
        }
        return failing
    }
}

/// The level (1.3): one state within 5° of the awaited photo's target, another beyond it. It gates nothing.
public enum Level {
    public static let tolerance = 5.0

    /// The level's own state, in both axes.
    public static func onTarget(_ deviation: Tilt.Deviation) -> Bool {
        hypot(deviation.across, deviation.along) <= tolerance
    }

    /// The tilt alone, which the status `Target 25°` reads.
    public static func onTarget(tilt: Double, awaiting: PhotoRole) -> Bool {
        abs(tilt - awaiting.targetTilt) <= tolerance
    }
}
