/// A signal row of the review and meal detail (7.5); its copy is `meal-review.md`'s.
public enum Signal: String, Sendable, Codable, CaseIterable {
    /// Calibration, full wording.
    case uncalibrated
    /// Calibration, softened wording.
    case calibrationUnverified
    case liquidOverEstimate
    case liquidNotEstimated
    case unknownRegion
    case madeWithoutMeasurements
}

/// The signals of a meal, in the order of the second table of section 7 (7.5; estimation design,
/// Estimate, confidence and signals). Each holds for the meal as estimated, except the unknown
/// region, which follows the rows.
public enum Signals {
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
        let unknown = Set(estimate.foods.filter { $0.kind == .unknown }.map(\.number))
        if state.rows.contains(where: { unknown.contains($0.number) && !$0.removed && $0.current.food == nil && $0.current.carbohydratePerGram == nil }) {
            signals.append(.unknownRegion)
        }
        if estimate.degraded == .measurements {
            signals.append(.madeWithoutMeasurements)
        }
        return signals
    }

    /// Judged on the chosen method's factors, or a blend's methods' (Q23): full wording where a solid
    /// food of the list has no factor or one marked uncalibrated, softened where one is calibrated
    /// but not verified on the device, otherwise none. Never on a stub meal or one made without
    /// measurements.
    static func calibration(_ estimate: Estimate) -> Signal? {
        guard !estimate.stub, estimate.degraded == nil, let chosen = estimate.chosen else { return nil }
        let methods = estimate.order?.blend(chosen)?.map(\.method) ?? [chosen]
        var unverified = false
        for food in estimate.foods where food.kind == .solid {
            for method in methods {
                guard let entry = food.methods.first(where: { $0.method == method })?.calibration, entry.status == .calibrated else {
                    return .uncalibrated
                }
                unverified = unverified || !entry.deviceVerified
            }
        }
        return unverified ? .calibrationUnverified : nil
    }
}
