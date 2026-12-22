import Observation

/// The one model behind the review and meal detail (10.1, 11.2). It holds the meal's corrections and
/// the state they fold to; on the review a correction joins the unsaved list.
@MainActor @Observable
public final class MealEditor {
    public private(set) var corrections: [Correction]
    public private(set) var state: MealState

    public init(estimate: Estimate, corrections: [Correction] = [], database: FoodDatabase) {
        let state = MealState(estimate: estimate, corrections: corrections, database: database)
        self.corrections = corrections
        self.state = state
    }

    public func apply(_ correction: Correction) {
        corrections.append(correction)
        state.apply(correction)
    }
}
