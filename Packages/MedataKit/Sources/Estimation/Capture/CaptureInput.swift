import Foundation

/// One top-down photo, or a top-down photo then an oblique one.
public enum CapturePath: String, Sendable, Codable, CaseIterable {
    case oneView, twoView
}

/// The settings an estimate depends on, read once at the shutter tap. No stage reads `UserDefaults`.
public struct CaptureSettings: Sendable, Codable, Equatable {
    public var path: CapturePath
    /// What the AR session reports; false under `Depth sensor off` (13.11).
    public var hasDepthSensor: Bool
    /// Developer mode is on and `Oblique tilt unlocked` is set (13.9).
    public var obliqueTiltUnlocked: Bool
    /// The user's estimate order, where they have set one (13.12).
    public var userOrder: [MethodName]?

    public init(path: CapturePath, hasDepthSensor: Bool, obliqueTiltUnlocked: Bool, userOrder: [MethodName]?) {
        self.path = path
        self.hasDepthSensor = hasDepthSensor
        self.obliqueTiltUnlocked = obliqueTiltUnlocked
        self.userOrder = userOrder
    }
}

/// Everything a capture gives the estimator besides the build's data files.
public struct CaptureInput: Sendable, Codable, Equatable {
    public var attempt: UUID
    public var path: CapturePath
    public var top: CapturedFrame
    public var oblique: CapturedFrame?
    /// The top-down card's corners from the card detector, 2-view only (4.16).
    public var card: CardCorners?
    public var settings: CaptureSettings

    public init(
        attempt: UUID, path: CapturePath, top: CapturedFrame, oblique: CapturedFrame?, card: CardCorners?,
        settings: CaptureSettings
    ) {
        self.attempt = attempt
        self.path = path
        self.top = top
        self.oblique = oblique
        self.card = card
        self.settings = settings
    }
}
