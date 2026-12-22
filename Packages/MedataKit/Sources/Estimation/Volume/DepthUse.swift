/// Whether a capture's depth is usable (4.11, 13.11). A capture without usable depth is treated in
/// every rule as one from a phone with no depth sensor.
public enum DepthUse {
    public static let minimumCoverage = 0.30

    /// The share of the top-down food area whose nearest depth-map pixel is a reading: a distance the
    /// sensor gives at its highest confidence. `lens` is the photo's.
    public static func coverage(mask: FoodMask, lens: LensParameters, depth: DepthMap) -> Double {
        let rays = MaskRays(mask: mask, lens: lens)
        let area = rays.foodArea
        guard !area.isEmpty else { return 0 }
        let read = area.count { pixel in
            let index = DepthReader.nearest(rays.ray(pixel), lens: depth.lens)
            return depth.confidence[index] == DepthMap.highestConfidence && depth.millimetres[index].isFinite
        }
        return Double(read) / Double(area.count)
    }

    /// The coverage, where the frame has a depth map, and whether depth is usable: the phone reports a
    /// depth sensor, the frame has a depth map, and the coverage is at least 0.30.
    public static func assess(_ view: ViewInput, hasDepthSensor: Bool) -> (coverage: Double?, usable: Bool) {
        guard let depth = view.depth else { return (nil, false) }
        let coverage = coverage(mask: view.mask, lens: view.lens, depth: depth)
        return (coverage, hasDepthSensor && coverage >= minimumCoverage)
    }
}
