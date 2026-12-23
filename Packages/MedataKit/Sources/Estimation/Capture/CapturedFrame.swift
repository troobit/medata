import Foundation

/// Which photo of a capture a frame is.
public enum PhotoRole: String, Sendable, Codable {
    case topDown, oblique
}

/// One top-down photo, or a top-down photo then an oblique one.
public enum CapturePath: String, Sendable, Codable, CaseIterable {
    case oneView, twoView
}

/// The depth sensor's map: distance along +z in millimetres, row-major, with the sensor's
/// confidence (0, 1 or 2) as one byte per pixel beside it. A pixel the sensor gives no distance
/// for is `NaN`, never 0. It carries its own lens parameters.
public struct DepthMap: Sendable, Codable, Equatable {
    public var size: PixelSize
    public var lens: LensParameters
    /// Row-major little-endian `Float32`.
    public var millimetres: Data
    /// One byte per pixel, row-major.
    public var confidence: Data

    /// The sensor's highest confidence; only such a pixel is a depth reading (4.11).
    public static let highestConfidence: UInt8 = 2

    public init(size: PixelSize, lens: LensParameters, millimetres: [Float], confidence: [UInt8]) {
        precondition(millimetres.count == size.count && confidence.count == size.count, "a depth map holds one distance and one confidence per pixel")
        self.size = size
        self.lens = lens
        self.millimetres = Data(floats: millimetres)
        self.confidence = Data(confidence)
    }

    /// From the sensor's own values, in metres. Anything that is not a positive, finite distance is `NaN`.
    public init(size: PixelSize, lens: LensParameters, sensorMetres: [Float], confidence: [UInt8]) {
        self.init(
            size: size, lens: lens,
            millimetres: sensorMetres.map { $0.isFinite && $0 > 0 ? $0 * 1000 : .nan },
            confidence: confidence
        )
    }

    public var distances: [Float] { millimetres.floats }
    public var confidences: [UInt8] { [UInt8](confidence) }

    public func distance(x: Int, y: Int) -> Float {
        millimetres.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: (y * size.width + x) * MemoryLayout<Float>.size, as: Float.self) }
    }
}

/// The depth sensor's map as ARKit gives it: metres, at the map's own size.
public struct SensorDepth: Sendable {
    public var size: PixelSize
    public var metres: [Float]
    public var confidence: [UInt8]

    public init(size: PixelSize, metres: [Float], confidence: [UInt8]) {
        self.size = size
        self.metres = metres
        self.confidence = confidence
    }
}

/// One camera frame as the package sees it. ARKit stops here: the app converts each `ARFrame`
/// to this value, and nothing in the package imports ARKit.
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
    /// Raised each time tracking starts or restarts. Two photos pair only when theirs match.
    public var sessionGeneration: Int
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

    /// From ARKit's values, as plain matrices and arrays: the 3 × 3 intrinsics and the 4 × 4
    /// camera transform by column, and the depth map in metres. ARKit's metres are multiplied by
    /// 1,000 here, once, and its camera axes are flipped by `CameraPose`.
    public init(
        role: PhotoRole, takenAt: Date, photo: Data, size: PixelSize,
        arkitIntrinsics: [[Float]], arkitWorldFromCamera: [[Float]], arkitDepth: SensorDepth?,
        sessionGeneration: Int, displayOrientation: Orientation
    ) {
        let lens = LensParameters(
            fx: Double(arkitIntrinsics[0][0]), fy: Double(arkitIntrinsics[1][1]),
            cx: Double(arkitIntrinsics[2][0]), cy: Double(arkitIntrinsics[2][1]), size: size
        )
        var pose = CameraPose(arkitWorldFromCamera: arkitWorldFromCamera)
        pose.worldFromCamera.translation *= 1000
        // ARKit's depth map shows the same view as the photo, at its own size.
        let depth = arkitDepth.map {
            DepthMap(size: $0.size, lens: lens.scaled(to: $0.size), sensorMetres: $0.metres, confidence: $0.confidence)
        }
        self.init(
            role: role, takenAt: takenAt, photo: photo, size: size, lens: lens, pose: pose, depth: depth,
            sessionGeneration: sessionGeneration, displayOrientation: displayOrientation
        )
    }
}

/// A card's four corners in top-down photo pixels, in order round its outline, as `CardDetector`
/// found them (4.16). Whether they are a valid card is `CardPose`'s check.
public struct CardCorners: Sendable, Codable, Equatable {
    public var points: [PixelPoint]

    public init(points: [PixelPoint]) {
        self.points = points
    }

    /// The same outline made larger about its centre: `share` 0.05 is 5 % larger.
    public func grown(by share: Double) -> CardCorners {
        guard !points.isEmpty else { return self }
        let count = Double(points.count)
        let (centreX, centreY) = (points.reduce(0) { $0 + $1.x } / count, points.reduce(0) { $0 + $1.y } / count)
        return CardCorners(points: points.map {
            PixelPoint(x: centreX + ($0.x - centreX) * (1 + share), y: centreY + ($0.y - centreY) * (1 + share))
        })
    }

    /// Whether a position is inside the outline, by counting the edges a line to its right crosses.
    public func contains(_ point: PixelPoint) -> Bool {
        var inside = false
        for index in points.indices {
            let (a, b) = (points[index], points[(index + 1) % points.count])
            if (a.y > point.y) != (b.y > point.y), point.x < a.x + (point.y - a.y) / (b.y - a.y) * (b.x - a.x) {
                inside.toggle()
            }
        }
        return inside
    }
}

/// The settings that change an estimate, read once at the shutter tap. No stage reads `UserDefaults`.
public struct CaptureSettings: Sendable, Codable, Equatable {
    public var path: CapturePath
    public var hasDepthSensor: Bool
    public var obliqueTiltUnlocked: Bool
    /// The user's estimate order, where they have set one (13.12).
    public var estimateOrder: [MethodName]?

    public init(path: CapturePath, hasDepthSensor: Bool, obliqueTiltUnlocked: Bool, estimateOrder: [MethodName]? = nil) {
        self.path = path
        self.hasDepthSensor = hasDepthSensor
        self.obliqueTiltUnlocked = obliqueTiltUnlocked
        self.estimateOrder = estimateOrder
    }
}

/// Everything the estimator receives for one attempt.
public struct CaptureInput: Sendable, Codable, Equatable {
    public var attempt: UUID
    public var path: CapturePath
    public var top: CapturedFrame
    public var oblique: CapturedFrame?
    /// Top-down corners from `CardDetector`, 2-view only (4.16).
    public var card: CardCorners?
    public var settings: CaptureSettings

    public init(attempt: UUID, path: CapturePath, top: CapturedFrame, oblique: CapturedFrame?, card: CardCorners?, settings: CaptureSettings) {
        self.attempt = attempt
        self.path = path
        self.top = top
        self.oblique = oblique
        self.card = card
        self.settings = settings
    }
}
