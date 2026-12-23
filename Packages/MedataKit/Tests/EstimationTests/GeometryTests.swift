import Foundation
import Testing
@testable import Estimation

/// The geometry types at the ARKit boundary (estimation design, Geometry at the ARKit boundary).
struct GeometryTests {
    // MARK: Rigid transforms

    @Test func aTransformComposedWithItsInverseIsTheIdentityForRotatedPoses() {
        let poses = [
            RigidTransform.rotation(about: Vector3(1, 0, 0), degrees: 25, translation: Vector3(10, 350, -40)),
            RigidTransform.rotation(about: Vector3(1, 2, 3), degrees: 117, translation: Vector3(-200, 15, 90)),
            RigidTransform.rotation(about: Vector3(0, -1, 4), degrees: -63, translation: Vector3(0, 0, 500)),
        ]
        for pose in poses {
            expectIdentity(pose.inverse() * pose)
            expectIdentity(pose * pose.inverse())
        }
    }

    @Test func aTransformMovesAPointAndItsInverseMovesItBack() {
        let pose = RigidTransform.rotation(about: Vector3(0, 0, 1), degrees: 90, translation: Vector3(5, 0, 0))
        let moved = pose.apply(Vector3(1, 0, 0))
        expectClose(moved, Vector3(5, 1, 0))
        expectClose(pose.inverse().apply(moved), Vector3(1, 0, 0))
    }

    @Test func betweenTwoDownwardPoses25DegreesApartIs25Degrees() {
        let top = Poses.lookingDown(height: 350)
        let oblique = Poses.tilted(25, height: 350)
        #expect(abs(RigidTransform.between(top, oblique).angleDegrees - 25) < 1e-9)
    }

    @Test func betweenTakesAPointFromTheFirstCameraToTheSecond() {
        let top = Poses.lookingDown(height: 350)
        let oblique = Poses.tilted(25, height: 350)
        let inTop = Vector3(12, -7, 350)
        let world = top.worldFromCamera.apply(inTop)
        expectClose(RigidTransform.between(top, oblique).apply(inTop), oblique.worldFromCamera.inverse().apply(world))
    }

    // MARK: ARKit conversion

    @Test func theARKitPoseFlipsYAndZ() {
        // An ARKit camera looking straight down: +x right, +y up the image, +z back toward the viewer.
        let arkit: [[Float]] = [[1, 0, 0, 0], [0, 0, -1, 0], [0, 1, 0, 0], [0.1, 0.35, -0.2, 1]]
        let pose = CameraPose(arkitWorldFromCamera: arkit).worldFromCamera
        #expect(pose.xAxis == Vector3(1, 0, 0))
        #expect(pose.yAxis == Vector3(0, 0, 1))
        #expect(pose.zAxis == Vector3(0, -1, 0))
    }

    @Test func aFrameFromARKitValuesMultipliesMetresByAThousandOnce() throws {
        let arkit: [[Float]] = [[1, 0, 0, 0], [0, 0, -1, 0], [0, 1, 0, 0], [0.5, 0.25, -0.125, 1]]
        let frame = CapturedFrame(
            role: .topDown, takenAt: Date(timeIntervalSinceReferenceDate: 800_000_000), photo: Data([1, 2, 3]),
            size: PixelSize(width: 1920, height: 1440),
            arkitIntrinsics: [[1500, 0, 0], [0, 1498, 0], [960, 720, 1]],
            arkitWorldFromCamera: arkit,
            arkitDepth: SensorDepth(size: PixelSize(width: 2, height: 2), metres: [0.5, 0.25, 0, .nan], confidence: [2, 1, 0, 2]),
            sessionGeneration: 3, displayOrientation: .right
        )
        #expect(frame.pose.worldFromCamera.translation == Vector3(500, 250, -125))
        #expect(Tilt.degrees(frame.pose) < 1e-9)
        #expect(frame.lens == LensParameters(fx: 1500, fy: 1498, cx: 960, cy: 720, size: PixelSize(width: 1920, height: 1440)))

        let depth = try #require(frame.depth)
        #expect(depth.distance(x: 0, y: 0) == 500)
        #expect(depth.distance(x: 1, y: 0) == 250)
        #expect(depth.confidences == [2, 1, 0, 2])
        // The depth map's lens parameters are its own: the photo's, at the map's size.
        #expect(depth.lens.size == PixelSize(width: 2, height: 2))
        #expect(abs(depth.lens.fx - 1500.0 * 2 / 1920) < 1e-12)
        #expect(abs(depth.lens.cy - 720.0 * 2 / 1440) < 1e-12)
    }

    @Test func aDepthPixelWithNoDistanceIsNaNNeverZero() {
        let depth = DepthMap(
            size: PixelSize(width: 3, height: 1), lens: Self.lens,
            sensorMetres: [0, -.infinity, .nan], confidence: [0, 0, 0]
        )
        #expect(depth.distances.allSatisfy { $0.isNaN })
    }

    // MARK: Tilt

    @Test func tiltIsZeroLookingStraightDownAnd25AtTheObliqueTarget() {
        #expect(Tilt.degrees(Poses.lookingDown(height: 350)) < 1e-9)
        #expect(abs(Tilt.degrees(Poses.tilted(25, height: 350)) - 25) < 1e-9)
        #expect(abs(Tilt.degrees(Poses.tilted(-25, height: 350)) - 25) < 1e-9)
        #expect(abs(Tilt.degrees(Poses.tilted(90, height: 350)) - 90) < 1e-9)
    }

    // MARK: Image orientation

    @Test func theOrientationIsTheViewRotationAnglesQuarterTurnAndPortraitWithoutOne() {
        let expected: [(Double?, Orientation)] = [
            (0, .up), (90, .right), (180, .down), (270, .left), (nil, .right),
            // Any other angle is at the nearest quarter turn.
            (44, .up), (46, .right), (170, .down), (300, .left), (350, .up), (.nan, .right),
        ]
        for (angle, orientation) in expected {
            #expect(Orientation(viewRotationAngle: angle) == orientation, "\(String(describing: angle))")
        }
    }

    // MARK: Level deviation

    @Test func theDeviationIsNothingOnEachTargetAndGrowsTowardTheRaisedEdge() {
        // `Poses.tilted` raises the image's top edge, which is the screen's in `.up`.
        for (pose, target, across, along) in [
            (Poses.lookingDown(height: 350), 0.0, 0.0, 0.0), (Poses.tilted(25, height: 350), 25, 0, 0),
            (Poses.tilted(10, height: 350), 0, 0, 10), (Poses.tilted(35, height: 350), 25, 0, 10),
            (Poses.tilted(-10, height: 350), 0, 0, -10), (Poses.tilted(15, height: 350), 25, 0, -10),
            // About the world's z axis: +10° raises the image's right edge, −10° its left.
            (Poses.turned(10, about: Vector3(0, 0, 1)), 0, -10, 0), (Poses.turned(-10, about: Vector3(0, 0, 1)), 0, 10, 0),
        ] {
            expectClose(Tilt.deviation(pose, target: target, orientation: .up), across, along)
        }
    }

    @Test func theDeviationIsInTheScreensAxesInEveryOrientation() {
        for orientation in Orientation.allCases {
            let top = PixelPoint(x: 0.5, y: 0), right = PixelPoint(x: 1, y: 0.5)
            expectClose(Tilt.deviation(Poses.raised(top, by: 25, shown: orientation), target: 25, orientation: orientation), 0, 0)
            expectClose(Tilt.deviation(Poses.raised(top, by: 35, shown: orientation), target: 25, orientation: orientation), 0, 10)
            expectClose(Tilt.deviation(Poses.raised(right, by: 10, shown: orientation), target: 0, orientation: orientation), -10, 0)
        }
        // In portrait the image's top is the screen's right, so 25° there is off the oblique target.
        expectClose(Tilt.deviation(Poses.tilted(25, height: 350), target: 25, orientation: .right), -25, -25)
    }

    @Test func theDeviationsLengthIsTheTiltFromStraightDown() {
        for axis in [Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(1, 0, 1), Vector3(1, 0, -1), Vector3(2, 0, 1)] {
            for degrees in stride(from: -15.0, through: 15, by: 2.5) {
                let pose = Poses.turned(degrees, about: axis)
                for orientation in Orientation.allCases {
                    let deviation = Tilt.deviation(pose, target: 0, orientation: orientation)
                    #expect(abs(hypot(deviation.across, deviation.along) - Tilt.degrees(pose)) < 0.1, "\(degrees)° about \(axis)")
                }
            }
        }
    }

    // MARK: Codable

    @Test func captureInputRoundTripsThroughCodableToEqualBytes() throws {
        let top = Self.frame(.topDown, pose: Poses.lookingDown(height: 350))
        var oblique = Self.frame(.oblique, pose: Poses.tilted(25, height: 350))
        oblique.depth = nil
        let input = CaptureInput(
            attempt: UUID(), path: .twoView, top: top, oblique: oblique,
            card: CardCorners(points: [PixelPoint(x: 10, y: 10), PixelPoint(x: 95.6, y: 10), PixelPoint(x: 95.6, y: 64), PixelPoint(x: 10, y: 64)]),
            settings: CaptureSettings(path: .twoView, hasDepthSensor: true, obliqueTiltUnlocked: false, estimateOrder: [MethodName("fused"), MethodName("depth")])
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let first = try encoder.encode(input)
        let decoded = try JSONDecoder().decode(CaptureInput.self, from: first)
        #expect(decoded == input)
        #expect(try encoder.encode(decoded) == first)
    }

    // MARK: Fixtures

    private static let lens = LensParameters(fx: 1500, fy: 1500, cx: 960, cy: 720, size: PixelSize(width: 1920, height: 1440))

    private static func frame(_ role: PhotoRole, pose: CameraPose) -> CapturedFrame {
        let depthSize = PixelSize(width: 4, height: 3)
        return CapturedFrame(
            role: role, takenAt: Date(timeIntervalSinceReferenceDate: 800_000_000.123), photo: Data((0..<64).map { UInt8($0) }),
            size: lens.size, lens: lens, pose: pose,
            depth: DepthMap(
                size: depthSize, lens: lens.scaled(to: depthSize),
                millimetres: [350, 349.5, .nan, 351, 350, 350, 320.25, .nan, 350, 350, 350, 350],
                confidence: [2, 2, 0, 1, 2, 2, 2, 0, 2, 2, 2, 2]
            ),
            sessionGeneration: 1, displayOrientation: .right
        )
    }

    private func expectIdentity(_ transform: RigidTransform, sourceLocation: SourceLocation = #_sourceLocation) {
        expectClose(transform.xAxis, Vector3(1, 0, 0), sourceLocation: sourceLocation)
        expectClose(transform.yAxis, Vector3(0, 1, 0), sourceLocation: sourceLocation)
        expectClose(transform.zAxis, Vector3(0, 0, 1), sourceLocation: sourceLocation)
        expectClose(transform.translation, Vector3(0, 0, 0), sourceLocation: sourceLocation)
    }

    private func expectClose(_ deviation: Tilt.Deviation, _ across: Double, _ along: Double, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(abs(deviation.across - across) < 1e-9 && abs(deviation.along - along) < 1e-9, "\(deviation) is not (\(across), \(along))", sourceLocation: sourceLocation)
    }

    private func expectClose(_ a: Vector3, _ b: Vector3, sourceLocation: SourceLocation = #_sourceLocation) {
        let difference = a - b
        #expect((difference * difference).sum().squareRoot() < 1e-9, "\(a) is not \(b)", sourceLocation: sourceLocation)
    }
}

/// Camera poses for tests: +x right, +y down the image, +z forward.
enum Poses {
    /// A camera `height` mm above the world's origin, looking straight down.
    static func lookingDown(height: Double) -> CameraPose {
        CameraPose(worldFromCamera: RigidTransform(
            xAxis: Vector3(1, 0, 0), yAxis: Vector3(0, 0, 1), zAxis: Vector3(0, -1, 0), translation: Vector3(0, height, 0)
        ))
    }

    /// The downward camera turned `degrees` about the world's x axis.
    static func tilted(_ degrees: Double, height: Double) -> CameraPose {
        turned(degrees, about: Vector3(1, 0, 0), height: height)
    }

    /// The downward camera turned `degrees` about an axis of the world.
    static func turned(_ degrees: Double, about axis: Vector3, height: Double = 350) -> CameraPose {
        CameraPose(worldFromCamera: .rotation(about: axis, degrees: degrees) * lookingDown(height: height).worldFromCamera)
    }

    /// The downward camera with one edge of the screen raised by `degrees`: `edge` is that edge's
    /// middle, in shares of the photo as it is shown.
    static func raised(_ edge: PixelPoint, by degrees: Double, shown orientation: Orientation) -> CameraPose {
        let point = orientation.photo(edge, in: PixelSize(width: 1, height: 1))
        let toEdge = lookingDown(height: 0).worldFromCamera.rotate(Vector3(point.x - 0.5, point.y - 0.5, 0))
        return turned(degrees, about: toEdge.cross(World.up))
    }
}
