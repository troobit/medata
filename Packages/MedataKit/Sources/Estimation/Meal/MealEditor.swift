import Foundation
import Observation

/// The model behind the review and meal detail: a meal's state and the corrections that give it.
@Observable
@MainActor
public final class MealEditor {
    public private(set) var state: MealState
    public private(set) var corrections: [Correction]
    private let database: FoodDatabase

    public init(estimate: Estimate, corrections: [Correction] = [], database: FoodDatabase) {
        self.corrections = corrections
        self.database = database
        state = MealState(estimate: estimate, corrections: corrections, database: database)
    }

    /// Appends a correction; the state is folded again from the estimate, so nothing is updated in place.
    public func apply(_ correction: Correction) {
        corrections.append(correction)
        state = MealState(estimate: state.estimate, corrections: corrections, database: database)
    }
}
