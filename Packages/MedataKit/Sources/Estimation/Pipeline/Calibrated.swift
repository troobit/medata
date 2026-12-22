/// The one place a measured volume meets its calibration factor (4.8, 4.22; estimation design, The
/// estimate order and the chosen method). A change of food calls it again with the food chosen (10.5).
public enum Calibrated {
    /// The factor a food's volume by a method is multiplied by: the food's own for the method, and 1
    /// for a liquid, for `Unknown food` (no food) and for a food with no entry for the method.
    public static func factor(food: Food?, method: MethodName) -> Double {
        guard let food, food.kind == .solid, let entry = food.calibration[method.rawValue] else { return 1 }
        return entry.factor
    }

    /// Food `number`'s volume by `method`, in cm³, calibrated as `food`. For a blend of the result's
    /// order, the weighted mean of its methods' calibrated volumes, and nothing where any of them has
    /// none. Nil where the method was not worked out or gave the food no volume.
    public static func volume(of number: Int, food: Food?, by method: MethodName, in result: VolumeResult) -> Double? {
        if let measured = result.methods.first(where: { $0.method == method }) {
            return measured.volumes[number].map { $0 * factor(food: food, method: method) }
        }
        guard let weights = result.order.blend(method) else { return nil }
        var (sum, total) = (0.0, 0.0)
        for weight in weights {
            guard let part = result.methods.first(where: { $0.method == weight.method })?.volumes[number] else { return nil }
            sum += weight.weight * part * factor(food: food, method: weight.method)
            total += weight.weight
        }
        return total > 0 ? sum / total : nil
    }
}
