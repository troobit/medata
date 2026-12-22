import Foundation
import simd

/// The distance the telemetry line shows and the shutter gate reads (1.4, 1.5): to the food in view,
/// not to the centre of the frame.
public enum FoodDistance {
    /// Millimetres from the camera to the food the live segmenter last found, or, with no food in
    /// view, to what is at the frame's centre. Where the frame has depth at those pixels it is the
    /// median depth over them; otherwise the distance to where the ray through the food area's
    /// centre (or the frame's) meets the horizontal plane at `planeHeight`, in world millimetres.
    /// Nil where neither is there to measure.
    public static func measure(food: FoodMask?, lens: LensParameters, pose: CameraPose, depth: DepthMap?, planeHeight: Double?) -> Double? {
        let points = measured(food, photo: lens.size)
        if let depth, let median = median(points.compactMap { reading(depth, at: $0, photo: lens.size) }) {
            return median
        }
        guard let planeHeight else { return nil }
        return rayToPlane(through: centre(of: points), lens: lens, pose: pose, height: planeHeight)
    }

    /// The point the ray to the plane goes through: the food area's centre, or the frame's.
    public static func centre(food: FoodMask?, photo: PixelSize) -> PixelPoint {
        centre(of: measured(food, photo: photo))
    }

    /// The food area's pixels, or the frame's centre where there is no food.
    static func measured(_ food: FoodMask?, photo: PixelSize) -> [PixelPoint] {
        let points = food.map(foodPoints) ?? []
        return points.isEmpty ? [PixelPoint(x: Double(photo.width) / 2, y: Double(photo.height) / 2)] : points
    }

    static func centre(of points: [PixelPoint]) -> PixelPoint {
        PixelPoint(x: points.reduce(0) { $0 + $1.x } / Double(points.count), y: points.reduce(0) { $0 + $1.y } / Double(points.count))
    }

    /// The photo positions of a mask's food-area pixels, at each pixel's centre.
    static func foodPoints(_ mask: FoodMask) -> [PixelPoint] {
        var points: [PixelPoint] = []
        for y in 0..<mask.size.height {
            for x in 0..<mask.size.width where FoodList.isFoodArea(mask.classAt(x: x, y: y)) {
                points.append(PixelPoint(x: (Double(x) + 0.5) * mask.scale, y: (Double(y) + 0.5) * mask.scale))
            }
        }
        return points
    }

    /// The depth-map pixel nearest a photo position, where it has a distance.
    static func reading(_ depth: DepthMap, at point: PixelPoint, photo: PixelSize) -> Double? {
        let x = min(depth.size.width - 1, max(0, Int(point.x * Double(depth.size.width) / Double(photo.width))))
        let y = min(depth.size.height - 1, max(0, Int(point.y * Double(depth.size.height) / Double(photo.height))))
        let value = depth.millimetres[y * depth.size.width + x]
        return value.isFinite ? Double(value) : nil
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// The distance along the ray through `point` to the plane y = `height`; nil where the ray does not reach it.
    static func rayToPlane(through point: PixelPoint, lens: LensParameters, pose: CameraPose, height: Double) -> Double? {
        let direction = simd_normalize(pose.worldFromCamera.rotation * SIMD3((point.x - lens.cx) / lens.fx, (point.y - lens.cy) / lens.fy, 1))
        let origin = pose.worldFromCamera.translation
        guard direction.y != 0 else { return nil }
        let distance = (height - origin.y) / direction.y
        return distance > 0 ? distance : nil
    }
}
