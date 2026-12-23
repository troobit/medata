// Estimation: the estimation pipeline, the food database and the meal record. Depends on Platform and Records (estimation design).
import Foundation

// One convention holds everywhere in the package (estimation design, Geometry at the ARKit
// boundary): lengths in millimetres; the world is ARKit's, +y up; the camera frame is the
// image's, +x right, +y down, +z forward; pixels are in sensor orientation.

/// A point or direction in three dimensions.
public typealias Vector3 = SIMD3<Double>

extension Vector3 {
    func dot(_ other: Vector3) -> Double { (self * other).sum() }

    func cross(_ other: Vector3) -> Vector3 {
        Vector3(y * other.z - z * other.y, z * other.x - x * other.z, x * other.y - y * other.x)
    }

    var length: Double { dot(self).squareRoot() }

    var normalised: Vector3 { self / length }
}

/// The world frame: ARKit's gravity-aligned one. Up is this constant, never a per-frame field.
public enum World {
    public static let up = Vector3(0, 1, 0)
}

/// A rotation and a translation. `xAxis`, `yAxis` and `zAxis` are where the unit axes go.
public struct RigidTransform: Sendable, Codable, Equatable {
    public var xAxis: Vector3
    public var yAxis: Vector3
    public var zAxis: Vector3
    public var translation: Vector3

    public init(xAxis: Vector3, yAxis: Vector3, zAxis: Vector3, translation: Vector3) {
        self.xAxis = xAxis
        self.yAxis = yAxis
        self.zAxis = zAxis
        self.translation = translation
    }

    public static let identity = RigidTransform(
        xAxis: Vector3(1, 0, 0), yAxis: Vector3(0, 1, 0), zAxis: Vector3(0, 0, 1), translation: Vector3(0, 0, 0)
    )

    /// A turn of `degrees` about `axis`, counter-clockwise seen from the axis's tip, then a move by `translation`.
    public static func rotation(about axis: Vector3, degrees: Double, translation: Vector3 = Vector3(0, 0, 0)) -> RigidTransform {
        let unit = axis.normalised
        let radians = degrees * .pi / 180
        let (sine, cosine) = (sin(radians), cos(radians))
        // Rodrigues' formula, applied to each unit axis.
        func turned(_ v: Vector3) -> Vector3 {
            v * cosine + unit.cross(v) * sine + unit * (unit.dot(v) * (1 - cosine))
        }
        return RigidTransform(
            xAxis: turned(Vector3(1, 0, 0)), yAxis: turned(Vector3(0, 1, 0)), zAxis: turned(Vector3(0, 0, 1)), translation: translation
        )
    }

    public func rotate(_ direction: Vector3) -> Vector3 {
        xAxis * direction.x + yAxis * direction.y + zAxis * direction.z
    }

    public func apply(_ point: Vector3) -> Vector3 {
        rotate(point) + translation
    }

    /// The only inverse in the package.
    public func inverse() -> RigidTransform {
        let back = RigidTransform(
            xAxis: Vector3(xAxis.x, yAxis.x, zAxis.x), yAxis: Vector3(xAxis.y, yAxis.y, zAxis.y),
            zAxis: Vector3(xAxis.z, yAxis.z, zAxis.z), translation: Vector3(0, 0, 0)
        )
        return RigidTransform(xAxis: back.xAxis, yAxis: back.yAxis, zAxis: back.zAxis, translation: -back.rotate(translation))
    }

    /// `a * b` applies `b` first.
    public static func * (a: RigidTransform, b: RigidTransform) -> RigidTransform {
        RigidTransform(
            xAxis: a.rotate(b.xAxis), yAxis: a.rotate(b.yAxis), zAxis: a.rotate(b.zAxis), translation: a.apply(b.translation)
        )
    }

    /// The transform from the first photo's camera frame to the second's: `second.inverse() * first`.
    /// Computed here and nowhere else.
    public static func between(_ first: CameraPose, _ second: CameraPose) -> RigidTransform {
        second.worldFromCamera.inverse() * first.worldFromCamera
    }

    /// The angle of the rotation, in degrees.
    public var angleDegrees: Double {
        let cosine = (xAxis.x + yAxis.y + zAxis.z - 1) / 2
        return acos(min(1, max(-1, cosine))) * 180 / .pi
    }
}

/// Where the camera was: the transform from its frame to the world's.
public struct CameraPose: Sendable, Codable, Equatable {
    public var worldFromCamera: RigidTransform

    public init(worldFromCamera: RigidTransform) {
        self.worldFromCamera = worldFromCamera
    }

    /// From ARKit's camera transform, four columns of four. ARKit's camera axes (+y up, +z
    /// backward) are flipped here, once. The translation keeps the matrix's unit, so the only
    /// caller is `CapturedFrame`'s ARKit initialiser, which converts it to millimetres.
    init(arkitWorldFromCamera columns: [[Float]]) {
        func vector(_ column: [Float]) -> Vector3 {
            Vector3(Double(column[0]), Double(column[1]), Double(column[2]))
        }
        worldFromCamera = RigidTransform(
            xAxis: vector(columns[0]), yAxis: -vector(columns[1]), zAxis: -vector(columns[2]), translation: vector(columns[3])
        )
    }
}

/// The angle between the camera's +z axis and straight down: 0° looking straight down. The one
/// definition the telemetry line, the gate and the estimate share. The level shows `deviation`.
public enum Tilt {
    public static func degrees(_ pose: CameraPose) -> Double {
        let cosine = pose.worldFromCamera.zAxis.normalised.dot(-World.up)
        return acos(min(1, max(-1, cosine))) * 180 / .pi
    }

    /// The tilt from a photo's target as two angles in degrees, in the screen's axes. Raising the
    /// screen's top edge makes `along` positive; raising its right edge makes `across` negative.
    public struct Deviation: Sendable, Equatable {
        public var across: Double
        public var along: Double

        public init(across: Double, along: Double) {
            self.across = across
            self.along = along
        }
    }

    /// On target at (0, 0), which is the screen's top edge raised by `target` whichever way the
    /// phone is turned: down is turned to the screen's axes before the target is taken off.
    public static func deviation(_ pose: CameraPose, target: Double, orientation: Orientation) -> Deviation {
        let down = pose.worldFromCamera.inverse().rotate(-World.up)
        let (x, y) = switch orientation {
        case .up: (down.x, down.y)
        case .right: (-down.y, down.x)
        case .down: (-down.x, -down.y)
        case .left: (down.y, -down.x)
        }
        return Deviation(across: asin(min(1, max(-1, x))) * 180 / .pi, along: atan2(y, down.z) * 180 / .pi - target)
    }
}

/// A width and height in whole pixels.
public struct PixelSize: Sendable, Codable, Hashable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var count: Int { width * height }
}

/// A position in an image, in pixels from its top-left corner; a pixel's centre is at its index plus a half.
public struct PixelPoint: Sendable, Codable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A pinhole camera's parameters, in pixels of the image they belong to, with that image's size.
public struct LensParameters: Sendable, Codable, Equatable {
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

    /// The same lens for the same view at another size.
    public func scaled(to other: PixelSize) -> LensParameters {
        let (sx, sy) = (Double(other.width) / Double(size.width), Double(other.height) / Double(size.height))
        return LensParameters(fx: fx * sx, fy: fy * sy, cx: cx * sx, cy: cy * sy, size: other)
    }
}

/// How the sensor-orientation image is turned to be shown upright. Used only to draw.
public enum Orientation: String, Sendable, Codable, CaseIterable {
    /// Shown as it is.
    case up
    /// Turned a quarter clockwise, as for a phone held upright.
    case right
    /// Turned a half.
    case down
    /// Turned a quarter counter-clockwise.
    case left

    /// From the angle, in degrees, that ARKit gives for turning the camera's image to be level with
    /// the interface: the nearest quarter turn, and portrait until there is an angle.
    public init(viewRotationAngle angle: Double?) {
        let quarters = ((angle ?? 90) / 90).rounded()
        self = switch quarters.truncatingRemainder(dividingBy: 4) {
        case 0: .up
        case 2: .down
        case 3: .left
        default: .right
        }
    }
}

/// Where the points of a sensor-orientation photo are once it is shown upright, and back. Points
/// are in units of the given size: photo pixels, or shares of the photo with a size of 1 × 1.
extension Orientation {
    /// The size of the photo shown upright.
    public func uprightSize(of size: PixelSize) -> PixelSize {
        switch self {
        case .up, .down: size
        case .right, .left: PixelSize(width: size.height, height: size.width)
        }
    }

    /// A point of the photo, as shown upright.
    public func upright(_ point: PixelPoint, in size: PixelSize) -> PixelPoint {
        let (width, height) = (Double(size.width), Double(size.height))
        return switch self {
        case .up: point
        case .right: PixelPoint(x: height - point.y, y: point.x)
        case .down: PixelPoint(x: width - point.x, y: height - point.y)
        case .left: PixelPoint(x: point.y, y: width - point.x)
        }
    }

    /// The photo's point that is shown at a point of the upright image. `size` is the photo's own.
    public func photo(_ point: PixelPoint, in size: PixelSize) -> PixelPoint {
        let (width, height) = (Double(size.width), Double(size.height))
        return switch self {
        case .up: point
        case .right: PixelPoint(x: point.y, y: height - point.x)
        case .down: PixelPoint(x: width - point.x, y: height - point.y)
        case .left: PixelPoint(x: width - point.y, y: point.x)
        }
    }
}

extension Data {
    /// Row-major `Float32` values, in the byte order of every device the app runs on (little-endian).
    init(floats: [Float]) {
        self = floats.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    var floats: [Float] {
        var values = [Float](repeating: 0, count: count / MemoryLayout<Float>.size)
        _ = values.withUnsafeMutableBytes { copyBytes(to: $0) }
        return values
    }
}
