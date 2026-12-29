import ARKit
import AVFoundation
import Estimation
import Foundation
import Platform
import RealityKit
import Synchronization
import UIKit

/// The AR session behind the capture page, and the only type that touches ARKit (estimation
/// design, Capture surface). It is thin: it owns the `ARSession`, converts each frame to the
/// package's `CapturedFrame`, sets the torch and gives the preview its camera. Every decision is
/// `CaptureFlow`'s.
final class CaptureSession: NSObject, FrameSource, ARSessionDelegate {
    let frames: AsyncStream<CameraFrame>
    private(set) var hasDepthSensor = false
    private(set) var sessionGeneration = 0
    let still: CGImage? = nil

    private let arSession = ARSession()
    private var configuration = ARWorldTrackingConfiguration()
    /// What lets a `RealityView` draw `arSession`.
    private let tracking = SpatialTrackingSession()
    private var stopping: Task<Void, Never>?
    private let continuation: AsyncStream<CameraFrame>.Continuation
    /// `DeveloperMode.isOn` and the stored switch, read at each start (13.11).
    private let depthSensorOff: () -> Bool
    private var torchOn = false
    /// What the frame conversion reads, on the session's own queue.
    private let shared = Mutex(Shared())

    private struct Shared {
        var generation = 0
        var planeHeight: Double?
        var planes = Throttle(interval: Telemetry.interval)
        #if DEBUG
        var stored: CameraFrame?
        #endif
    }

    #if DEBUG
    /// Gives `stored` in place of each frame of the camera, which runs as ever (training design, Trial copy).
    func replaceFrames(with stored: CameraFrame) {
        shared.withLock { $0.stored = stored }
    }
    #endif

    init(depthSensorOff: @escaping () -> Bool) {
        (frames, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.depthSensorOff = depthSensorOff
        super.init()
        arSession.delegate = self
        // Frames are converted off the main actor (14.1).
        arSession.delegateQueue = DispatchQueue(label: "rtob.MeData.capture.frames", qos: .userInitiated)
    }

    deinit {
        continuation.finish()
    }

    func start() async {
        // So that a stop still under way does not end what this start sets up.
        await stopping?.value
        sessionGeneration += 1
        hasDepthSensor = !depthSensorOff() && ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
        let generation = sessionGeneration
        shared.withLock {
            $0.generation = generation
            $0.planeHeight = nil
        }
        configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal]
        if hasDepthSensor { configuration.frameSemantics.insert(.sceneDepth) }
        arSession.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        // The torch does not survive a start, so it is set again after each (design, Risks).
        applyTorch()
    }

    func pause() {
        arSession.pause()
        stopping = Task { [tracking] in await tracking.stop() }
    }

    /// Gives `arSession` to the `RealityView` that is being made, for its spatial tracking camera to
    /// draw. RealityKit takes an app's own session only for a `RealityView` that exists, and a new
    /// one with no session given to it starts a default session of its own, which would compete for
    /// the camera. So every `RealityView` calls this as it is made, before it sets its camera.
    func attachToRealityView() async {
        // The call is in the device SDK alone. The simulator, which runs no ARKit, uses `FixedFrameSource`.
        #if !targetEnvironment(simulator)
        await tracking.run(.init(tracking: [.camera], sceneUnderstanding: [], camera: .back), session: arSession, arConfiguration: configuration)
        #endif
    }

    /// The camera's image as it stands, level with the interface, for a note's screenshot (training 10.2).
    func image() -> UIImage? {
        guard let image = arSession.currentFrame.flatMap({ CameraFrame.image(of: $0.capturedImage) }) else { return nil }
        let orientation = Estimation.Orientation(viewRotationAngle: arSession.viewRotationAngle.map { Double($0) })
        return UIImage(cgImage: image, scale: 1, orientation: .init(orientation))
    }

    func setTorch(_ on: Bool) {
        torchOn = on
        applyTorch()
    }

    private func applyTorch() {
        guard let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera, device.hasTorch,
              (try? device.lockForConfiguration()) != nil
        else { return }
        device.torchMode = torchOn ? .on : .off
        device.unlockForConfiguration()
    }

    // MARK: ARSessionDelegate

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        // The plane under the frame's centre is asked for at the rate the distance is shown.
        let now = Date.now
        let (generation, planeHeight) = shared.withLock { shared in
            if shared.planes.pass(at: now) {
                let query = frame.raycastQuery(from: CGPoint(x: 0.5, y: 0.5), allowing: .estimatedPlane, alignment: .horizontal)
                if let hit = session.raycast(query).first {
                    shared.planeHeight = Double(hit.worldTransform.columns.3.y) * 1000
                }
            }
            return (shared.generation, shared.planeHeight)
        }
        let image = frame.capturedImage
        let intrinsics = frame.camera.intrinsics
        let transform = frame.camera.transform
        let converted = CapturedFrame(
            role: .topDown, takenAt: now, photo: Data(),
            size: PixelSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image)),
            arkitIntrinsics: [intrinsics.columns.0, intrinsics.columns.1, intrinsics.columns.2].map { [$0.x, $0.y, $0.z] },
            arkitWorldFromCamera: [transform.columns.0, transform.columns.1, transform.columns.2, transform.columns.3].map { [$0.x, $0.y, $0.z, $0.w] },
            arkitDepth: frame.sceneDepth.flatMap(Self.depth), sessionGeneration: generation,
            displayOrientation: Estimation.Orientation(viewRotationAngle: session.viewRotationAngle.map { Double($0) })
        )
        #if DEBUG
        if var stored = shared.withLock({ $0.stored }) {
            stored.frame.takenAt = now
            stored.frame.sessionGeneration = generation
            continuation.yield(stored)
            return
        }
        #endif
        var tracking = false
        if case .normal = frame.camera.trackingState { tracking = true }
        continuation.yield(CameraFrame(frame: converted, pixels: .buffer(image), tracking: tracking, planeHeight: planeHeight))
    }

    /// The sensor's depth map in metres with its confidence, row by row through each buffer's stride.
    nonisolated private static func depth(_ data: ARDepthData) -> SensorDepth? {
        let map = data.depthMap
        let size = PixelSize(width: CVPixelBufferGetWidth(map), height: CVPixelBufferGetHeight(map))
        guard let metres: [Float] = values(of: map, size: size) else { return nil }
        // Where the sensor gives no confidence every reading counts as its highest.
        let confidence: [UInt8] = data.confidenceMap.flatMap { values(of: $0, size: size) } ?? [UInt8](repeating: DepthMap.highestConfidence, count: size.count)
        return SensorDepth(size: size, metres: metres, confidence: confidence)
    }

    nonisolated private static func values<Value: BitwiseCopyable>(of buffer: CVPixelBuffer, size: PixelSize) -> [Value]? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              CVPixelBufferGetWidth(buffer) == size.width, CVPixelBufferGetHeight(buffer) == size.height
        else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var values: [Value] = []
        values.reserveCapacity(size.count)
        for row in 0..<size.height {
            let start = base.advanced(by: row * stride).assumingMemoryBound(to: Value.self)
            values.append(contentsOf: UnsafeBufferPointer(start: start, count: size.width))
        }
        return values
    }
}

/// Camera access, asked when the capture page first appears (platform 3.4).
nonisolated struct CameraAccess: Sendable {
    var state: @Sendable () -> PermissionState
    /// Asks the user where they have not been asked; gives whether access is granted.
    var request: @Sendable () async -> Bool

    static let system = CameraAccess(
        state: {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: .granted
            case .notDetermined: .undetermined
            default: .denied
            }
        },
        request: { await AVCaptureDevice.requestAccess(for: .video) }
    )

    /// Access as given, with nothing asked of the system.
    static func fixed(_ granted: Bool) -> CameraAccess {
        CameraAccess(state: { granted ? .granted : .denied }, request: { granted })
    }
}
