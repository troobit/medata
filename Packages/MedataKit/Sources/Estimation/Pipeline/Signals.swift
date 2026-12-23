/// A row the review and meal detail show while its condition holds (7.5).
public enum Signal: String, Sendable, Codable, CaseIterable {
    case calibrationFull, calibrationSoftened, liquidOverEstimate, liquidNotEstimated, unknownRegion, withoutMeasurements
}

public enum Signals {
    /// The signals of the second table of section 7 that hold for a meal, in that table's order.
    public static func of(_ state: MealState) -> [Signal] {
        let estimate = state.estimate
        var signals: [Signal] = []
        if let calibration = calibration(estimate) {
            signals.append(calibration)
        }
        if estimate.foods.contains(where: { $0.note == .liquidMeasured }) {
            signals.append(.liquidOverEstimate)
        }
        if estimate.unsupportedLiquid || estimate.foods.contains(where: { $0.note == .liquidLeftOut }) {
            signals.append(.liquidNotEstimated)
        }
        // An `Unknown food` row that has not been given a food, by the user or by a remote model, or removed.
        if state.rows.contains(where: { $0.kind == .unknown && !$0.added && $0.food == nil && $0.current.amountAtAll == nil && !$0.removed }) {
            signals.append(.unknownRegion)
        }
        if estimate.degraded == .measurements {
            signals.append(.withoutMeasurements)
        }
        return signals
    }

    /// Judged on the chosen method's factors as recorded, or for a blend on those of every method
    /// it names, over the solid foods from the food list. Never on a stub meal or a meal made
    /// without measurements.
    private static func calibration(_ estimate: Estimate) -> Signal? {
        guard !estimate.stub, estimate.degraded == nil, let chosen = estimate.chosenMethod else { return nil }
        let names = estimate.order.weights(ofBlend: chosen).map { Array($0.keys) } ?? [chosen]
        var softened = false
        for food in estimate.foods where food.kind == .solid && food.food != nil {
            for name in names {
                let factor = food.methods.first { $0.method == name }
                // A food with no factor for the method counts as uncalibrated.
                guard let factor, factor.status == .calibrated else { return .calibrationFull }
                if factor.deviceVerified != true { softened = true }
            }
        }
        return softened ? .calibrationSoftened : nil
    }
}
