import Estimation
import Platform

/// Where the capture page's frames come from (estimation design, Capture surface): `CaptureSession`
/// on a phone, and on the simulator under `MODEL_STUB` `FixedFrameSource`, which gives one stored frame.
protocol FrameSource: AnyObject {
    /// False where the phone has no depth sensor, and under `Depth sensor off` (13.11).
    var hasDepthSensor: Bool { get }
    /// Raised by every `start` (1.8); two photos pair only when theirs match.
    var generation: Int { get }
    var isRunning: Bool { get }
    /// Handed the live readings while running: at most ten times a second, and whenever tracking changes.
    var onReadings: ((LiveReadings) -> Void)? { get set }
    /// Whether the live segmenter runs. The page sets it only while the flow is `live` (design, Live segmenter).
    var segmentsLive: Bool { get set }
    /// Camera access, asked of the system the first time (platform 3.4).
    func requestAccess() async -> PermissionState
    /// Starts tracking again from the beginning and raises `generation`.
    func start()
    func pause()
    /// Lights the scene continuously while on (1.2).
    func setTorch(_ on: Bool)
    /// The newest frame as a photo for `role`, encoded once.
    func takePhoto(_ role: PhotoRole) async throws -> CapturedFrame
}

/// Why a photo could not be taken, in at most three words (7.2).
struct PhotoError: EstimateError {
    let kind: String

    /// The session is not running, or has given no frame yet.
    static let noFrame = PhotoError(kind: "no frame")
    /// The frame could not be encoded.
    static let notEncoded = PhotoError(kind: "photo not encoded")
}
