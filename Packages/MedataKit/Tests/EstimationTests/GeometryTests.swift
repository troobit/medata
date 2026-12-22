import Foundation
import simd
import Testing
@testable import Estimation

/// The one geometric convention and its conversion from ARKit's (estimation design, Geometry at the
/// ARKit boundary; 1.3, 1.4, 4.9).
struct GeometryTests {
    @Test(arguments: [
        Poses.tilted(25, at: [40, 320, -150]),
        Poses.tilted(-70, at: [-12, 410, 33]),
        CameraPose(worldFromCamera: RigidTransform(
            rotation: Poses.rotation(about: [0.3, -1, 0.7], degrees: 137), translation: [250, -80, 1200]
        )),
    ])
    func anInverseComposedWithItsTransformIsTheIdentity(pose: CameraPose) {
        let transform = pose.worldFromCamera
        #expect(Poses.close(transform.inverse() * transform, .identity))
        #expect(Poses.close(transform * transform.inverse(), .identity))
    }

    @Test func betweenTwoDownwardPosesTwentyFiveDegreesApartIsTwentyFiveDegrees() {
        let top = Poses.down(at: [0, 350, 0])
        let oblique = Poses.tilted(25, at: [0, 317, -148])
        let between = RigidTransform.between(top, oblique)
        #expect(abs(Poses.angle(of: between) - 25) < 1e-9)
        // It takes a point in the top-down camera's frame to the oblique camera's.
        let point: SIMD3<Double> = [12, -30, 340]
        let viaWorld = oblique.worldFromCamera.inverse().apply(top.worldFromCamera.apply(point))
        #expect(simd_reduce_max(simd_abs(between.apply(point) - viaWorld)) < 1e-9)
    }

    @Test func theArkitPoseFlipsYAndZ() {
        // ARKit's identity camera looks along world −z with its +y up.
        let identity = CameraPose(arkitWorldFromCamera: matrix_identity_float4x4)
        #expect(identity.worldFromCamera.rotation[0] == [1, 0, 0])
        #expect(identity.worldFromCamera.rotation[1] == [0, -1, 0])
        #expect(identity.worldFromCamera.rotation[2] == [0, 0, -1])

        let turned = simd_float4x4(simd_quatf(angle: .pi / 6, axis: [0, 1, 0]))
        var arkit = turned
        arkit.columns.3 = [1, 2, 3, 1]
        let pose = CameraPose(arkitWorldFromCamera: arkit)
        let expected = simd_double3x3(simd_quatd(angle: .pi / 6, axis: [0, 1, 0]))
        #expect(simd_reduce_max(simd_abs(pose.worldFromCamera.rotation[0] - expected[0])) < 1e-6)
        #expect(simd_reduce_max(simd_abs(pose.worldFromCamera.rotation[1] + expected[1])) < 1e-6)
        #expect(simd_reduce_max(simd_abs(pose.worldFromCamera.rotation[2] + expected[2])) < 1e-6)
        // Axes only: the translation keeps the units it was given.
        #expect(pose.worldFromCamera.translation == [1, 2, 3])
    }

    @Test func aFrameFromArkitValuesIsInMillimetresOnce() throws {
        let frame = Self.arkitFrame(metres: [0.35, 0.36, 0.37, 0.38, 0.39, 0.40])
        #expect(simd_reduce_max(simd_abs(frame.pose.worldFromCamera.translation - [100, 350, -200])) < 1e-3)
        let depth = try #require(frame.depth)
        #expect(depth.millimetres == [350, 360, 370, 380, 390, 400])
        #expect(depth.confidence == [2, 2, 1, 0, 2, 1])
        // The lens parameters belong to the image they are given with; the depth map carries its own.
        #expect(frame.lens == LensParameters(fx: 1440, fy: 1440, cx: 960, cy: 720, size: PixelSize(width: 1920, height: 1440)))
        #expect(depth.lens == LensParameters(fx: 2.25, fy: 2, cx: 1.5, cy: 1, size: PixelSize(width: 3, height: 2)))
    }

    @Test func aDepthPixelWithNoDistanceIsNaNNeverZero() throws {
        let frame = Self.arkitFrame(metres: [0.35, 0, .nan, -1, .infinity, 0.4])
        let depth = try #require(frame.depth)
        #expect(depth.millimetres[0] == 350)
        #expect(depth.millimetres[1...4].allSatisfy { $0.isNaN })
        #expect(depth.millimetres[5] == 400)
    }

    @Test(arguments: [0.0, 5, 25, 40, 90])
    func tiltIsTheAngleFromStraightDown(degrees: Double) {
        #expect(abs(Tilt.degrees(Poses.tilted(degrees)) - degrees) < 1e-9)
        #expect(abs(Tilt.degrees(Poses.tilted(-degrees)) - degrees) < 1e-9)
    }

    @Test func tiltIsZeroLookingStraightDownAndTwentyFiveAtTheObliqueTarget() {
        #expect(Tilt.degrees(Poses.down()) == 0)
        #expect(Tilt.target(for: .topDown) == 0)
        #expect(Tilt.target(for: .oblique) == 25)
        #expect(abs(Tilt.degrees(Poses.tilted(Tilt.target(for: .oblique))) - 25) < 1e-9)
        // Turning about the optical axis changes nothing.
        let down = Poses.down().worldFromCamera
        let spun = CameraPose(worldFromCamera: RigidTransform(
            rotation: down.rotation * Poses.rotation(about: [0, 0, 1], degrees: 70), translation: down.translation
        ))
        #expect(abs(Tilt.degrees(spun)) < 1e-6)
    }

    @Test func aCaptureInputRoundTripsThroughCodableToEqualBytes() throws {
        let top = Self.arkitFrame(metres: [0.35, 0, .nan, 0.38, 0.39, 0.40])
        var oblique = top
        oblique.role = .oblique
        oblique.depth = nil
        oblique.pose = Poses.tilted(25, at: [0, 317, -148])
        let input = CaptureInput(
            attempt: UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!,
            path: .twoView, top: top, oblique: oblique,
            card: CardCorners(topLeft: PixelPoint(x: 100, y: 120.5), topRight: PixelPoint(x: 400, y: 118),
                              bottomRight: PixelPoint(x: 402, y: 310), bottomLeft: PixelPoint(x: 98, y: 312.25)),
            settings: CaptureSettings(path: .twoView, hasDepthSensor: true, obliqueTiltUnlocked: false,
                                      userOrder: [MethodName(rawValue: "own"), MethodName(rawValue: "depth")])
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let bytes = try encoder.encode(input)
        let decoded = try JSONDecoder().decode(CaptureInput.self, from: bytes)
        let again = try encoder.encode(decoded)
        #expect(again == bytes)
        #expect(decoded.top.depth?.millimetres[1].isNaN == true)
        #expect(decoded.settings.userOrder == [MethodName(rawValue: "own"), MethodName(rawValue: "depth")])
        // A method name is a bare string, as the estimate order's file and the user's setting write it.
        #expect(String(decoding: try encoder.encode(input.settings.userOrder), as: UTF8.self) == #"["own","depth"]"#)
        #expect(decoded.card == input.card)
    }

    /// A 1920 × 1440 frame with a 3 × 2 depth map, as ARKit gives them: metres, ARKit's axes, the
    /// intrinsics matrix of the captured image.
    static func arkitFrame(metres: [Float]) -> CapturedFrame {
        var transform = matrix_identity_float4x4
        transform.columns.3 = [0.1, 0.35, -0.2, 1]
        let intrinsics = simd_float3x3(columns: ([1440, 0, 0], [0, 1440, 0], [960, 720, 1]))
        return CapturedFrame(
            role: .topDown, takenAt: Date(timeIntervalSince1970: 1_798_000_000.125), photo: Data([1, 2, 3]),
            size: PixelSize(width: 1920, height: 1440),
            arkitIntrinsics: intrinsics, arkitWorldFromCamera: transform,
            arkitDepth: ARKitDepth(size: PixelSize(width: 3, height: 2), metres: metres, confidence: [2, 2, 1, 0, 2, 1]),
            sessionGeneration: 3, displayOrientation: .right
        )
    }
}
