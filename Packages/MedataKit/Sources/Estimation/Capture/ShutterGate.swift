import Foundation

/// A condition of the shutter table (2.1). Its raw value is the `shutter.blocked` line's code.
public enum ShutterCondition: String, Sendable, Codable, CaseIterable {
    /// Position tracking is not established.
    case tracking
    /// A photo is being taken or an estimate is running.
    case busy
    /// The food is nearer than 25 cm.
    case tooClose
    /// The food is beyond 50 cm, or its distance is not known.
    case tooFar
    /// No food was seen in the live view within the last 750 ms.
    case noFood
    /// The oblique photo's tilt is not within ±15° of 25°.
    case tilt
    /// No card was seen in the live view within the last 750 ms.
    case noCard
}

/// What the shutter's conditions are judged on, at one moment.
public struct GateInput: Sendable, Equatable {
    public var awaiting: PhotoRole
    public var path: CapturePath
    public var trackingEstablished: Bool
    /// A photo is being taken or an estimate is running.
    public var busy: Bool
    /// Millimetres from the camera to the food; nil where it cannot be measured.
    public var distance: Double?
    /// Degrees, as `Tilt.degrees` gives it.
    public var tilt: Double
    public var foodSeenAt: Date?
    public var cardSeenAt: Date?
    public var at: Date
    public var hasDepthSensor: Bool
    /// Developer mode is on and `Oblique tilt unlocked` is set (13.9).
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

/// The shutter's conditions (2.1). The shutter is enabled when none fails; the first that fails
/// names the chip a tap shows (2.2).
public enum ShutterGate {
    /// Millimetres.
    public static let distance = 250.0...500.0
    /// How recently food, or a card, must have been seen in the live view.
    public static let seenWithin: TimeInterval = 0.75
    /// Degrees either side of the oblique target.
    public static let obliqueTolerance = 15.0

    /// The conditions that fail, in the order of the table in section 2.
    public static func failing(_ input: GateInput) -> [ShutterCondition] {
        var failing: [ShutterCondition] = []
        if !input.trackingEstablished { failing.append(.tracking) }
        if input.busy { failing.append(.busy) }
        if let distance = input.distance, distance < Self.distance.lowerBound {
            failing.append(.tooClose)
        } else if !(input.distance.map(Self.distance.contains) ?? false) {
            // A distance that cannot be measured is not known to be within range.
            failing.append(.tooFar)
        }
        if input.awaiting == .topDown, !seen(input.foodSeenAt, at: input.at) { failing.append(.noFood) }
        if input.awaiting == .oblique, !input.obliqueTiltUnlocked,
           abs(input.tilt - Tilt.target(for: .oblique)) > obliqueTolerance {
            failing.append(.tilt)
        }
        if input.awaiting == .topDown, input.path == .twoView, !input.hasDepthSensor, !seen(input.cardSeenAt, at: input.at) {
            failing.append(.noCard)
        }
        return failing
    }

    private static func seen(_ seenAt: Date?, at: Date) -> Bool {
        guard let seenAt else { return false }
        return at.timeIntervalSince(seenAt) <= seenWithin
    }
}
