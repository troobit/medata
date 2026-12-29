import CoreGraphics
import CoreVideo
import Estimation
import Foundation
import VideoToolbox

/// One camera frame as a source gives it: the frame's geometry as the package's `CapturedFrame`,
/// whose photo is empty until the frame is taken as one, with the pixels beside it.
nonisolated struct CameraFrame: @unchecked Sendable {
    // `@unchecked`: a pixel buffer and an image are not `Sendable` in the SDK. Both are only read here.
    enum Pixels {
        case buffer(CVPixelBuffer)
        case image(CGImage)
    }

    var frame: CapturedFrame
    var pixels: Pixels
    /// The camera's position tracking is normal.
    var tracking: Bool
    /// The world height, in millimetres, of the horizontal plane the session estimates under the frame's centre.
    var planeHeight: Double?

    func image() -> CGImage? {
        switch pixels {
        case .image(let image): image
        case .buffer(let buffer): Self.image(of: buffer)
        }
    }

    static func image(of buffer: CVPixelBuffer) -> CGImage? {
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
        return image
    }
}

/// Where the capture page's frames come from (estimation design, Capture surface): `CaptureSession`
/// on a phone, and a fixed frame for a stub build on the simulator, which has no AR camera.
protocol FrameSource: AnyObject {
    /// As it stood at the last start. `Depth sensor off` makes it false (13.11).
    var hasDepthSensor: Bool { get }
    /// Raised by every start. Two photos pair only when theirs match.
    var sessionGeneration: Int { get }
    /// Every frame while the source runs; a slow reader gets the newest.
    var frames: AsyncStream<CameraFrame> { get }
    /// The picture a source with no camera shows in the preview's place.
    var still: CGImage? { get }

    /// Starts, or starts again after a pause. The source runs once it returns.
    func start() async
    func pause()
    func setTorch(_ on: Bool)
}

#if DEBUG
/// One stored frame, given ten times a second while started: looking straight down from 35 cm at
/// the stub models' disc, with depth and tracking established, so a stub build on the simulator
/// can take a photo and the app's tests can run the page (estimation tasks, 16). A test changes
/// `tracking` and `showsCard` while it runs.
final class FixedFrameSource: FrameSource {
    static let size = PixelSize(width: 480, height: 360)

    let hasDepthSensor: Bool
    /// Whether the frames given say position tracking is normal.
    var tracking = true
    /// Whether an ID-1 card lies by the plate in the frames given.
    var showsCard: Bool
    private(set) var sessionGeneration = 0
    let frames: AsyncStream<CameraFrame>
    var still: CGImage? { showsCard ? withCard : image }
    /// Whether the torch was last set on.
    private(set) var torchOn = false
    private(set) var isRunning = false

    private let continuation: AsyncStream<CameraFrame>.Continuation
    private let image: CGImage
    private let withCard: CGImage
    private let stored: CapturedFrame
    private var giving: Task<Void, Never>?

    /// `distance` is from the camera to the surface the food is on, in millimetres, and `tilt` the
    /// camera's angle from straight down, in degrees. With no depth sensor the frames carry no depth.
    init(distance: Double = 350, tilt: Double = 0, card: Bool = false, hasDepthSensor: Bool = true) {
        (frames, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.hasDepthSensor = hasDepthSensor
        showsCard = card
        image = Self.picture(card: false)
        withCard = Self.picture(card: true)
        let size = Self.size
        let lens = LensParameters(fx: 350, fy: 350, cx: Double(size.width) / 2, cy: Double(size.height) / 2, size: size)
        var pose = RigidTransform.rotation(about: Vector3(1, 0, 0), degrees: tilt)
            * RigidTransform(xAxis: Vector3(1, 0, 0), yAxis: Vector3(0, 0, 1), zAxis: Vector3(0, -1, 0), translation: Vector3(0, 0, 0))
        pose.translation = Vector3(0, distance, 0)
        stored = CapturedFrame(
            role: .topDown, takenAt: .now, photo: Data(), size: size, lens: lens, pose: CameraPose(worldFromCamera: pose),
            depth: hasDepthSensor ? Self.depth(lens: lens, distance: distance) : nil, sessionGeneration: 0, displayOrientation: .up
        )
    }

    /// Gives a stored capture's frame.
    init(stored: CapturedFrame, image: CGImage) {
        (frames, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        hasDepthSensor = stored.depth != nil
        showsCard = false
        (self.stored, self.image, withCard) = (stored, image, image)
    }

    deinit {
        giving?.cancel()
        continuation.finish()
    }

    func start() async {
        sessionGeneration += 1
        isRunning = true
        giving?.cancel()
        let (stored, generation, continuation) = (stored, sessionGeneration, continuation)
        giving = Task { [weak self] in
            while !Task.isCancelled, let self {
                var frame = stored
                frame.takenAt = .now
                frame.sessionGeneration = generation
                continuation.yield(CameraFrame(frame: frame, pixels: .image(still ?? image), tracking: tracking, planeHeight: 0))
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func pause() {
        isRunning = false
        giving?.cancel()
        giving = nil
    }

    func setTorch(_ on: Bool) {
        torchOn = on
    }

    /// What the sensor would see of the stub models' scene: a flat surface with a dome 30 mm high
    /// over the disc at the centre, whose radius is 20 % of the width.
    private static func depth(lens: LensParameters, distance: Double) -> DepthMap {
        let size = PixelSize(width: Self.size.width / 2, height: Self.size.height / 2)
        let radius = Double(size.width) * 0.2
        var distances = [Float](repeating: Float(distance), count: size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let (dx, dy) = (Double(x) + 0.5 - Double(size.width) / 2, Double(y) + 0.5 - Double(size.height) / 2)
                let reach = (dx * dx + dy * dy).squareRoot() / radius
                if reach < 1 {
                    distances[y * size.width + x] = Float(distance - 30 * (1 - reach * reach).squareRoot())
                }
            }
        }
        return DepthMap(size: size, lens: lens.scaled(to: size), millimetres: distances, confidence: [UInt8](repeating: 2, count: size.count))
    }

    /// Where the card lies in the picture, in pixels: 85.60 × 53.98 mm at a millimetre to the
    /// pixel, clear of the disc and of what surrounds it.
    static let card = CGRect(x: 372, y: 33, width: 85.6, height: 53.98)

    /// A grey table with a lighter disc where the stub segmenter finds its food, and a card where asked.
    private static func picture(card: Bool) -> CGImage {
        let (width, height) = (size.width, size.height)
        let radius = Double(width) * 0.2
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (dx, dy) = (Double(x) + 0.5 - Double(width) / 2, Double(y) + 0.5 - Double(height) / 2)
                let onCard = card && Self.card.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5))
                let grey: UInt8 = onCard ? 240 : (dx * dx + dy * dy).squareRoot() <= radius ? 225 : 70
                for channel in 0..<3 {
                    pixels[(y * width + x) * 4 + channel] = grey
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                  shouldInterpolate: false, intent: .defaultIntent
              )
        else { preconditionFailure("the fixed frame's picture is made from its own bytes") }
        return image
    }
}
#endif
