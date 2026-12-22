import Foundation
import simd
@testable import Estimation

/// Camera poses in the design's convention (Geometry at the ARKit boundary): world +y up,
/// millimetres, camera +x right, +y down the image, +z forward.
enum Poses {
    /// A camera at `position` looking straight down, the image's +x along world +x and its +y
    /// along world +z.
    static func down(at position: SIMD3<Double> = [0, 350, 0]) -> CameraPose {
        tilted(0, at: position)
    }

    /// The downward camera turned by `degrees` about its own +x axis, so that it looks that far
    /// from straight down.
    static func tilted(_ degrees: Double, at position: SIMD3<Double> = [0, 350, 0]) -> CameraPose {
        let downward = simd_double3x3(columns: ([1, 0, 0], [0, 0, 1], [0, -1, 0]))
        return CameraPose(worldFromCamera: RigidTransform(rotation: downward * rotation(about: [1, 0, 0], degrees: degrees), translation: position))
    }

    /// A camera `degrees` from straight down, as `tilted` turns it, looking at `target` from
    /// `distance` millimetres: a 2-view capture's oblique photo.
    static func oblique(_ degrees: Double = 25, looking target: SIMD3<Double> = .zero, from distance: Double = 350) -> CameraPose {
        var pose = tilted(degrees)
        pose.worldFromCamera.translation = target - distance * pose.worldFromCamera.rotation[2]
        return pose
    }

    /// A rotation by `degrees` about `axis`.
    static func rotation(about axis: SIMD3<Double>, degrees: Double) -> simd_double3x3 {
        simd_double3x3(simd_quatd(angle: degrees * .pi / 180, axis: simd_normalize(axis)))
    }

    /// The angle of a transform's rotation in degrees.
    static func angle(of transform: RigidTransform) -> Double {
        let r = transform.rotation
        let trace = r[0][0] + r[1][1] + r[2][2]
        return acos(min(1, max(-1, (trace - 1) / 2))) * 180 / .pi
    }

    /// Whether two transforms agree to within `tolerance` in every element.
    static func close(_ a: RigidTransform, _ b: RigidTransform, tolerance: Double = 1e-9) -> Bool {
        (0..<3).allSatisfy { column in
            simd_reduce_max(simd_abs(a.rotation[column] - b.rotation[column])) <= tolerance
        } && simd_reduce_max(simd_abs(a.translation - b.translation)) <= tolerance
    }
}
