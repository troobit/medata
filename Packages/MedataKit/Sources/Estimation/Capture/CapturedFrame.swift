import Foundation
import simd

/// Which photo of a capture a frame is.
public enum PhotoRole: String, Sendable, Codable, CaseIterable {
    case topDown, oblique
}

/// One AR frame as the estimate takes it, in the one convention of `Geometry.swift`. The photo is
/// the frame's own image, so its pose, lens parameters and depth belong to the same instant.
public struct CapturedFrame: Sendable, Codable, Equatable {
    public var role: PhotoRole
    /// The meal's time for the top-down photo (8.1).
    public var takenAt: Date
    /// HEIC, encoded once, after any card is blanked; no location or device metadata.
    public var photo: Data
    public var size: PixelSize
    public var lens: LensParameters
    public var pose: CameraPose
    /// Absent where the phone gave none.
    public var depth: DepthMap?
    /// Raised each time the AR session starts or restarts tracking; two photos pair only when theirs match.
    public var sessionGeneration: Int
    /// Used only to draw: pixels, masks, outlines and lens parameters stay in sensor orientation.
    public var displayOrientation: Orientation

    public init(
        role: PhotoRole, takenAt: Date, photo: Data, size: PixelSize, lens: LensParameters, pose: CameraPose,
        depth: DepthMap?, sessionGeneration: Int, displayOrientation: Orientation
    ) {
        self.role = role
        self.takenAt = takenAt
        self.photo = photo
        self.size = size
        self.lens = lens
        self.pose = pose
        self.depth = depth
        self.sessionGeneration = sessionGeneration
        self.displayOrientation = displayOrientation
    }

    static let millimetresPerMetre = 1000.0

    /// A frame from ARKit's values: `ARCamera.intrinsics` for the captured image, `ARCamera.transform`
    /// in metres, and the scene depth in metres. Metres become millimetres here and nowhere else,
    /// and a depth with no distance (not above zero, or not finite) becomes NaN.
    public init(
        role: PhotoRole, takenAt: Date, photo: Data, size: PixelSize,
        arkitIntrinsics: simd_float3x3, arkitWorldFromCamera: simd_float4x4, arkitDepth: ARKitDepth?,
        sessionGeneration: Int, displayOrientation: Orientation
    ) {
        let lens = LensParameters(
            fx: Double(arkitIntrinsics[0][0]), fy: Double(arkitIntrinsics[1][1]),
            cx: Double(arkitIntrinsics[2][0]), cy: Double(arkitIntrinsics[2][1]), size: size
        )
        var pose = CameraPose(arkitWorldFromCamera: arkitWorldFromCamera)
        pose.worldFromCamera.translation *= Self.millimetresPerMetre
        let depth = arkitDepth.map { DepthMap(arkit: $0, imageLens: lens) }
        self.init(
            role: role, takenAt: takenAt, photo: photo, size: size, lens: lens, pose: pose, depth: depth,
            sessionGeneration: sessionGeneration, displayOrientation: displayOrientation
        )
    }
}

extension DepthMap {
    /// ARKit's scene depth for an image with `imageLens`. Metres become millimetres here, for the
    /// photo and the live view alike, and a depth with no distance (not above zero, or not finite)
    /// becomes NaN.
    public init(arkit depth: ARKitDepth, imageLens: LensParameters) {
        self.init(
            size: depth.size, lens: imageLens.scaled(to: depth.size),
            millimetres: depth.metres.map { $0 > 0 && $0.isFinite ? $0 * Float(CapturedFrame.millimetresPerMetre) : .nan },
            confidence: depth.confidence
        )
    }
}

/// ARKit's scene depth for one frame, as plain arrays: metres and the confidence of each pixel.
public struct ARKitDepth: Sendable {
    public var size: PixelSize
    public var metres: [Float]
    public var confidence: [UInt8]

    public init(size: PixelSize, metres: [Float], confidence: [UInt8]) {
        self.size = size
        self.metres = metres
        self.confidence = confidence
    }
}

/// The card's four corners in the top-down photo's pixels, as the card detector found them (4.16).
public struct CardCorners: Sendable, Codable, Equatable {
    public var topLeft: PixelPoint
    public var topRight: PixelPoint
    public var bottomRight: PixelPoint
    public var bottomLeft: PixelPoint

    public init(topLeft: PixelPoint, topRight: PixelPoint, bottomRight: PixelPoint, bottomLeft: PixelPoint) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }
}
