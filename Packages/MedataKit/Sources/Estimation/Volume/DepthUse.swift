/// Whether a capture's depth is used (4.11, 13.11). A capture without usable depth is treated in
/// every rule as one from a phone with no depth sensor.
public enum DepthUse {
    /// The least depth coverage at which depth is usable.
    public static let leastCoverage = 0.30

    /// The share of the top-down food area whose nearest depth-map pixel has the sensor's highest confidence.
    public static func coverage(mask: FoodMask, depth: DepthMap) -> Double {
        let readings = DepthSampler(readings: depth, at: mask.size)
        let classes = mask.indices
        var (food, covered) = (0, 0)
        for y in 0..<mask.size.height {
            for x in 0..<mask.size.width where FoodList.isFoodArea(Int(classes[y * mask.size.width + x])) {
                food += 1
                if readings.nearestIsValid(x: x, y: y) { covered += 1 }
            }
        }
        return food == 0 ? 0 : Double(covered) / Double(food)
    }

    public static func isUsable(hasDepthSensor: Bool, mask: FoodMask, depth: DepthMap?) -> Bool {
        guard hasDepthSensor, let depth else { return false }
        return coverage(mask: mask, depth: depth) >= leastCoverage
    }
}
