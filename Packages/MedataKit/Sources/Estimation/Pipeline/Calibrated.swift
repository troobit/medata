/// The one place a measured volume meets its calibration factor (4.8, 4.22). A change of food
/// asks again with the chosen food, so the measured volume is reused (10.5).
public struct Calibrated: Sendable {
    private let methods: [MethodVolumes]
    private let order: PathOrder

    public init(methods: [MethodVolumes], order: PathOrder) {
        self.methods = methods
        self.order = order
    }

    public init(_ result: VolumeResult) {
        self.init(methods: result.methods, order: result.order)
    }

    /// The volume in cm³ of the food numbered `number`, taken as `food`, by a method or a blend
    /// of the order; `food` is nothing for `Unknown food`, which gives the measured volume. A
    /// blend gives the weighted mean of its methods' calibrated volumes, and nothing where any
    /// of them has none.
    public func volume(food: Food?, number: Int, method: MethodName) -> Double? {
        volume(number: number, method: method) { Self.factor(food: food, method: $0) }
    }

    /// The same, with the factor of each method given: the recorded factors of a meal, for one.
    public func volume(number: Int, method: MethodName, factor: (MethodName) -> Double) -> Double? {
        if let measured = methods.first(where: { $0.method == method }) {
            return measured.volumes[number].map { $0 * factor(method) }
        }
        guard let weights = order.weights(ofBlend: method) else { return nil }
        var (sum, total) = (0.0, 0.0)
        // In the order the methods were worked out, so the sum is the same on every run.
        for measured in methods {
            guard let weight = weights[measured.method] else { continue }
            guard let volume = measured.volumes[number] else { return nil }
            sum += weight * volume * factor(measured.method)
            total += weight
        }
        let allWorkedOut = weights.keys.allSatisfy { name in methods.contains { $0.method == name } }
        return allWorkedOut && total > 0 ? sum / total : nil
    }

    /// 1 for a liquid, for `Unknown food` and for a food with no entry for the method.
    public static func factor(food: Food?, method: MethodName) -> Double {
        guard let food, food.kind == .solid else { return 1 }
        return food.calibration[method.rawValue]?.factor ?? 1
    }
}
