import ARKit
import AVFoundation
import CoreImage
import Estimation
import Foundation
import Platform
import Synchronization
import UIKit

/// The only type that touches ARKit (estimation design, Capture surface). It owns the `ARSession`,
/// turns frames into the package's values, blanks any card and encodes the photo once, and sets the
/// torch. Every decision is `CaptureFlow`'s.
///
/// Frames arrive on a queue of their own; converting them, measuring the distance, the live
/// segmenter and the card detector run there and in detached tasks, never on the main actor (14.1).
final class CaptureSession: NSObject, FrameSource {
    /// The session `CameraPreview` draws.
    let session = ARSession()
    private(set) var hasDepthSensor = false
    private(set) var generation = 0
    private(set) var isRunning = false
    var onReadings: ((LiveReadings) -> Void)?
    var segmentsLive = true {
        didSet { processor.setSegmenting(segmentsLive) }
    }
    var detectsCards = false {
        didSet { processor.setDetectingCards(detectsCards) }
    }
    private var torchOn = false
    private let processor: FrameProcessor
    private let developerMode: DeveloperMode
    private let defaults: UserDefaults
    private let log: Log

    /// `segmenter` is the live segmenter's model, where the build has one.
    init(segmenter: (any SegmenterModel)?, developerMode: DeveloperMode, defaults: UserDefaults = .standard, log: Log = Log(category: "Capture")) {
        processor = FrameProcessor(segmenter: segmenter, log: log)
        self.developerMode = developerMode
        self.defaults = defaults
        self.log = log
        super.init()
        session.delegate = processor
        session.delegateQueue = processor.queue
        processor.deliver = { [weak self] readings in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                self.onReadings?(readings)
            }
        }
    }

    func requestAccess() async -> PermissionState {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .granted
        case .denied, .restricted: return .denied
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video) ? .granted : .denied
        @unknown default: return .denied
        }
    }

    /// Starts tracking from the beginning. `Depth sensor off` is read here (13.11).
    func start() {
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal]
        let depthSensorOff = developerMode.isOn && defaults.bool(forKey: CaptureModel.depthSensorOffKey)
        hasDepthSensor = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) && !depthSensorOff
        if hasDepthSensor {
            configuration.frameSemantics.insert(.sceneDepth)
        }
        generation += 1
        processor.reset(generation: generation, hasDepthSensor: hasDepthSensor)
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        isRunning = true
        // A running session may take the camera back to its own settings, so the torch is set again (design risk, phone check 4).
        applyTorch()
    }

    func pause() {
        isRunning = false
        session.pause()
    }

    func setTorch(_ on: Bool) {
        torchOn = on
        applyTorch()
    }

    private func applyTorch() {
        guard let device = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera, device.hasTorch,
              device.isTorchModeSupported(.on)
        else { return }
        do {
            try device.lockForConfiguration()
            device.torchMode = torchOn ? .on : .off
            device.unlockForConfiguration()
        } catch {
            log.error("torch.failed")
        }
    }

    func takePhoto(_ role: PhotoRole, findsCard: Bool, top: HeldTop?) async throws -> TakenPhoto {
        guard isRunning, let frame = session.currentFrame else { throw PhotoError.noFrame }
        let parts = FrameParts(frame)
        let generation = generation
        let orientation = Self.displayOrientation()
        let takenAt = Date.now - (ProcessInfo.processInfo.systemUptime - frame.timestamp)
        // Detached so that converting, detecting and encoding stay off the main actor (14.1).
        return try await Task.detached(priority: .userInitiated) {
            var frame = CapturedFrame(
                role: role, takenAt: takenAt, photo: Data(), size: parts.size, arkitIntrinsics: parts.intrinsics,
                arkitWorldFromCamera: parts.transform, arkitDepth: parts.depth.map(FrameParts.read), sessionGeneration: generation,
                displayOrientation: orientation
            )
            let card = findsCard ? CardDetector.card(in: parts.image) : nil
            let areas = CardBlanking.areas(found: card, lens: frame.lens, pose: frame.pose, top: top)
            guard let image = PhotoEncoder.image(parts.image), let photo = CardBlanking.encode(image, areas: areas) else {
                throw PhotoError.notEncoded
            }
            frame.photo = photo
            return TakenPhoto(frame: frame, card: card)
        }.value
    }

    /// How the sensor's image is turned to be drawn upright in the interface's orientation.
    private static func displayOrientation() -> Estimation.Orientation {
        let scene = UIApplication.shared.connectedScenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
        switch scene?.effectiveGeometry.interfaceOrientation {
        case .landscapeRight: return .up
        case .landscapeLeft: return .down
        case .portraitUpsideDown: return .left
        default: return .right
        }
    }
}

/// What a photo is made from, taken out of an `ARFrame` on the main actor so the frame itself is
/// not held. ARKit does not write a frame's buffers after it delivers it, so they may be read on
/// another thread; `CVPixelBuffer` is not marked `Sendable`, hence the unchecked conformance.
nonisolated struct FrameParts: @unchecked Sendable {
    let image: CVPixelBuffer
    let size: PixelSize
    let intrinsics: simd_float3x3
    let transform: simd_float4x4
    let depth: (map: CVPixelBuffer, confidence: CVPixelBuffer?)?

    init(_ frame: ARFrame) {
        image = frame.capturedImage
        size = PixelSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
        intrinsics = frame.camera.intrinsics
        transform = frame.camera.transform
        depth = frame.sceneDepth.map { ($0.depthMap, $0.confidenceMap) }
    }

    /// The scene depth as plain arrays: metres, and confidence 0, 1 or 2 (ARKit's `ARConfidenceLevel`).
    static func read(_ depth: (map: CVPixelBuffer, confidence: CVPixelBuffer?)) -> ARKitDepth {
        let size = PixelSize(width: CVPixelBufferGetWidth(depth.map), height: CVPixelBufferGetHeight(depth.map))
        let metres: [Float] = rows(of: depth.map, size: size, as: Float32.self)
        let confidence: [UInt8] = depth.confidence.map { rows(of: $0, size: size, as: UInt8.self) }
            ?? [UInt8](repeating: DepthMap.highestConfidence, count: size.count)
        return ARKitDepth(size: size, metres: metres, confidence: confidence)
    }

    private static func rows<Value>(of buffer: CVPixelBuffer, size: PixelSize, as _: Value.Type) -> [Value] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return [] }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var values: [Value] = []
        values.reserveCapacity(size.count)
        for y in 0..<size.height {
            let row = (base + y * stride).assumingMemoryBound(to: Value.self)
            values.append(contentsOf: UnsafeBufferPointer(start: row, count: size.width))
        }
        return values
    }
}

/// Converts the camera's image, in sensor orientation, for the photo's one encoding and for the
/// live segmenter.
nonisolated enum PhotoEncoder {
    static let context = CIContext()

    /// The image as one `CGImage`, which `CardBlanking.encode` blanks and encodes with no location
    /// or device metadata.
    static func image(_ buffer: CVPixelBuffer) -> CGImage? {
        let image = CIImage(cvPixelBuffer: buffer)
        return context.createCGImage(image, from: image.extent)
    }

    /// The image as 8-bit red, green and blue, scaled to fit `side`, for the live segmenter.
    static func rgb(_ buffer: CVPixelBuffer, fitting side: Int) -> DecodedPhoto? {
        let image = CIImage(cvPixelBuffer: buffer)
        let scale = Double(side) / Double(max(image.extent.width, image.extent.height))
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let size = PixelSize(width: Int(scaled.extent.width.rounded()), height: Int(scaled.extent.height.rounded()))
        var rgba = [UInt8](repeating: 0, count: size.count * 4)
        context.render(
            scaled, toBitmap: &rgba, rowBytes: size.width * 4, bounds: CGRect(x: 0, y: 0, width: size.width, height: size.height),
            format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        )
        var rgb = [UInt8](repeating: 0, count: size.count * 3)
        for pixel in 0..<size.count {
            rgb[pixel * 3] = rgba[pixel * 4]
            rgb[pixel * 3 + 1] = rgba[pixel * 4 + 1]
            rgb[pixel * 3 + 2] = rgba[pixel * 4 + 2]
        }
        return DecodedPhoto(size: size, rgb: rgb)
    }
}

/// Takes the session's frames on its own queue: tracking, tilt and distance at most ten times a
/// second and whenever tracking changes, and the live segmenter and the card detector each at most
/// four times a second with one run in flight. It keeps no frame.
nonisolated final class FrameProcessor: NSObject, ARSessionDelegate, Sendable {
    let queue = DispatchQueue(label: "rtob.MeData.capture.frames", qos: .userInitiated)
    private let segmenter: (any SegmenterModel)?
    private let log: Log
    private let state = Mutex(State())
    private let delivery = Mutex<(@Sendable (LiveReadings) -> Void)?>(nil)

    private struct State {
        var generation = 0
        var hasDepthSensor = false
        var everTracked = false
        var tracking = Tracking.initialising
        var telemetry = Throttle(interval: LiveRate.telemetry)
        var runs = LiveRuns()
        var segmenting = true
        /// The newest run's food mask, in the photo's pixels.
        var food: FoodMask?
        var foodSeenAt: Date?
        var cardRuns = LiveRuns()
        var detectingCards = false
        var cardSeenAt: Date?
    }

    init(segmenter: (any SegmenterModel)?, log: Log) {
        self.segmenter = segmenter
        self.log = log
    }

    /// Where the readings go; called on the processor's queue.
    var deliver: (@Sendable (LiveReadings) -> Void)? {
        get { delivery.withLock { $0 } }
        set { delivery.withLock { $0 = newValue } }
    }

    func reset(generation: Int, hasDepthSensor: Bool) {
        state.withLock {
            $0 = State(generation: generation, hasDepthSensor: hasDepthSensor, segmenting: $0.segmenting, detectingCards: $0.detectingCards)
        }
    }

    func setSegmenting(_ on: Bool) {
        state.withLock { $0.segmenting = on }
    }

    func setDetectingCards(_ on: Bool) {
        state.withLock { $0.detectingCards = on }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let pose = CameraPose(arkitWorldFromCamera: frame.camera.transform)
        let size = PixelSize(width: CVPixelBufferGetWidth(frame.capturedImage), height: CVPixelBufferGetHeight(frame.capturedImage))
        let intrinsics = frame.camera.intrinsics
        let lens = LensParameters(
            fx: Double(intrinsics[0][0]), fy: Double(intrinsics[1][1]), cx: Double(intrinsics[2][0]), cy: Double(intrinsics[2][1]), size: size
        )
        let seenAt = Date.now - (ProcessInfo.processInfo.systemUptime - frame.timestamp)
        let normal = if case .normal = frame.camera.trackingState { true } else { false }

        let (publish, startRun, startCardRun, food, hasDepthSensor) = state.withLock { state in
            state.everTracked = state.everTracked || normal
            let tracking: Tracking = normal ? .normal : state.everTracked ? .lost : .initialising
            let changed = tracking != state.tracking
            state.tracking = tracking
            let publish = state.telemetry.allows(at: frame.timestamp) || changed
            let startRun = state.segmenting && state.runs.start(at: frame.timestamp)
            let startCardRun = state.detectingCards && state.cardRuns.start(at: frame.timestamp)
            return (publish ? tracking : nil, startRun, startCardRun, state.food, state.hasDepthSensor)
        }
        if startRun { segment(frame.capturedImage, photo: size, seenAt: seenAt) }
        if startCardRun { detectCard(frame.capturedImage, seenAt: seenAt) }
        guard let tracking = publish else { return }

        let depth = frame.sceneDepth.map { DepthMap(arkit: FrameParts.read(($0.depthMap, $0.confidenceMap)), imageLens: lens) }
        var planeHeight: Double?
        if depth == nil {
            let centre = FoodDistance.centre(food: food, photo: size)
            let query = frame.raycastQuery(
                from: CGPoint(x: centre.x / Double(size.width), y: centre.y / Double(size.height)), allowing: .estimatedPlane, alignment: .horizontal
            )
            planeHeight = session.raycast(query).first.map { Double($0.worldTransform.columns.3.y) * 1000 }
        }
        let readings = LiveReadings(
            tracking: tracking, distance: FoodDistance.measure(food: food, lens: lens, pose: pose, depth: depth, planeHeight: planeHeight),
            tilt: Tilt.degrees(pose), foodSeenAt: state.withLock { $0.foodSeenAt }, cardSeenAt: state.withLock { $0.cardSeenAt }, at: .now,
            hasDepthSensor: hasDepthSensor, obliqueTiltUnlocked: false
        )
        log.debug("live.readings", .code(tracking.rawValue))
        deliver?(readings)
    }

    /// One run of the live segmenter, off the frame queue; its result counts only for the session it began in.
    private func segment(_ image: CVPixelBuffer, photo: PixelSize, seenAt: Date) {
        guard let segmenter else {
            state.withLock { $0.runs.finish() }
            return
        }
        let generation = state.withLock { $0.generation }
        let buffer = FrameParts.Buffer(image)
        Task.detached(priority: .utility) { [self] in
            var found: FoodMask?
            if let decoded = PhotoEncoder.rgb(buffer.value, fitting: segmenter.inputSide),
               let scores = try? await segmenter.scores(for: Letterbox.make(decoded, side: segmenter.inputSide)),
               let mask = LiveSegmentation.food(in: scores) {
                // The run's mask maps to the scaled image; this maps it to the photo.
                found = FoodMask(size: mask.size, scale: mask.scale * Double(photo.width) / Double(decoded.size.width), classes: mask.classes)
            }
            state.withLock { state in
                guard state.generation == generation else { return }
                state.runs.finish()
                state.food = found
                if found != nil { state.foodSeenAt = seenAt }
            }
            log.debug("live.segmented", .flag(found != nil))
        }
    }

    /// One run of the card detector, off the frame queue; its result counts only for the session it began in.
    private func detectCard(_ image: CVPixelBuffer, seenAt: Date) {
        let generation = state.withLock { $0.generation }
        let buffer = FrameParts.Buffer(image)
        Task.detached(priority: .utility) { [self] in
            let found = CardDetector.card(in: buffer.value) != nil
            state.withLock { state in
                guard state.generation == generation else { return }
                state.cardRuns.finish()
                if found { state.cardSeenAt = seenAt }
            }
            log.debug("live.card", .flag(found))
        }
    }
}

extension FrameParts {
    /// A pixel buffer handed to another thread; ARKit does not write it after delivering it.
    nonisolated struct Buffer: @unchecked Sendable {
        let value: CVPixelBuffer

        init(_ value: CVPixelBuffer) {
            self.value = value
        }
    }
}
