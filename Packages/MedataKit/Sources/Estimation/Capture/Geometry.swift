import Foundation
import simd

// The one geometric convention of MedataKit (estimation design, Geometry at the ARKit boundary):
// millimetres; ARKit's gravity-aligned world with +y up; the camera frame of the image, +x right,
// +y down, +z forward, origin at the lens; poses as `worldFromCamera`. Nothing here imports ARKit;
// its values arrive as plain matrices and arrays and are converted once, in `CapturedFrame.init`
// and `CameraPose.init(arkitWorldFromCamera:)`.

/// A width and height in pixels.
public struct PixelSize: Sendable, Codable, Hashable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var count: Int { width * height }
}

/// A position in an image's pixels, the origin at the top-left corner of the first pixel.
public struct PixelPoint: Sendable, Codable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A pinhole camera's lens parameters in pixels of the image they belong to, with that image's size.
public struct LensParameters: Sendable, Codable, Hashable {
    public var fx: Double
    public var fy: Double
    public var cx: Double
    public var cy: Double
    public var size: PixelSize

    public init(fx: Double, fy: Double, cx: Double, cy: Double, size: PixelSize) {
        self.fx = fx
        self.fy = fy
        self.cx = cx
        self.cy = cy
        self.size = size
    }

    /// The same lens for the same view at another image size.
    public func scaled(to size: PixelSize) -> LensParameters {
        let sx = Double(size.width) / Double(self.size.width)
        let sy = Double(size.height) / Double(self.size.height)
        return LensParameters(fx: fx * sx, fy: fy * sy, cx: cx * sx, cy: cy * sy, size: size)
    }
}

/// A rotation then a translation, in millimetres. `inverse()` is the only inverse.
public struct RigidTransform: Sendable, Equatable {
    /// Its columns are the source frame's axes in the target frame.
    public var rotation: simd_double3x3
    public var translation: SIMD3<Double>

    public init(rotation: simd_double3x3, translation: SIMD3<Double>) {
        self.rotation = rotation
        self.translation = translation
    }

    public static let identity = RigidTransform(rotation: matrix_identity_double3x3, translation: .zero)

    public func inverse() -> RigidTransform {
        let transposed = rotation.transpose
        return RigidTransform(rotation: transposed, translation: -(transposed * translation))
    }

    /// `lhs` after `rhs`.
    public static func * (lhs: RigidTransform, rhs: RigidTransform) -> RigidTransform {
        RigidTransform(rotation: lhs.rotation * rhs.rotation, translation: lhs.rotation * rhs.translation + lhs.translation)
    }

    public func apply(_ point: SIMD3<Double>) -> SIMD3<Double> {
        rotation * point + translation
    }

    /// The transform from one photo's camera to another's: `to.pose.inverse() * from.pose`. It is
    /// worked out here and nowhere else.
    public static func between(_ from: CameraPose, _ to: CameraPose) -> RigidTransform {
        to.worldFromCamera.inverse() * from.worldFromCamera
    }
}

extension RigidTransform: Codable {
    private enum CodingKeys: String, CodingKey {
        case rotation, translation
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let columns = try container.decode([SIMD3<Double>].self, forKey: .rotation)
        guard columns.count == 3 else {
            throw DecodingError.dataCorruptedError(forKey: .rotation, in: container, debugDescription: "A rotation has three columns")
        }
        rotation = simd_double3x3(columns: (columns[0], columns[1], columns[2]))
        translation = try container.decode(SIMD3<Double>.self, forKey: .translation)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode([rotation[0], rotation[1], rotation[2]], forKey: .rotation)
        try container.encode(translation, forKey: .translation)
    }
}

/// Where a camera was: the transform from its frame to the world's.
public struct CameraPose: Sendable, Codable, Equatable {
    public var worldFromCamera: RigidTransform

    public init(worldFromCamera: RigidTransform) {
        self.worldFromCamera = worldFromCamera
    }

    /// ARKit's `ARCamera.transform`. ARKit's camera has +y up and +z backward; they are flipped here,
    /// once. Axes only: the translation keeps the units it is given, and `CapturedFrame.init`
    /// converts ARKit's metres.
    public init(arkitWorldFromCamera matrix: simd_float4x4) {
        let column = { (index: Int) in SIMD3<Double>(Double(matrix[index].x), Double(matrix[index].y), Double(matrix[index].z)) }
        worldFromCamera = RigidTransform(
            rotation: simd_double3x3(columns: (column(0), -column(1), -column(2))),
            translation: column(3)
        )
    }
}

/// The world frame's fixed directions.
public enum World {
    /// Up, against gravity. It is never a per-frame value.
    public static let up = SIMD3<Double>(0, 1, 0)
}

/// The angle between the camera's +z axis and straight down. The level, the telemetry line, the
/// gate and the estimate all take it from here (1.3, 1.4).
public enum Tilt {
    /// 0° looking straight down.
    public static func degrees(_ pose: CameraPose) -> Double {
        let forward = pose.worldFromCamera.rotation[2]
        let cosine = simd_dot(simd_normalize(forward), -World.up)
        return acos(min(1, max(-1, cosine))) * 180 / .pi
    }

    /// The tilt each photo is taken at: 0° for the top-down photo, 25° for the oblique.
    public static func target(for role: PhotoRole) -> Double {
        switch role {
        case .topDown: 0
        case .oblique: 25
        }
    }
}

/// How a photo in sensor orientation is turned to be drawn upright, as `CGImagePropertyOrientation`
/// names it. It is used only to draw.
public enum Orientation: String, Sendable, Codable {
    case up, down, left, right
}
