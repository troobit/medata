import Foundation
import Observation

/// The one model behind the review and meal detail (10.1, 11.2). It holds the meal's corrections and
/// the state they fold to. On the review a correction joins the unsaved list through `apply(_:)`; on
/// meal detail it is written first, through `append(_:)`.
@MainActor @Observable
public final class MealEditor {
    public private(set) var corrections: [Correction]
    public private(set) var state: MealState
    /// Meal detail's meal and where its corrections are written; nil on the review.
    private let recorded: (id: UUID, store: MealStore)?

    /// The review's editor, over an estimate not yet recorded.
    public init(estimate: Estimate, corrections: [Correction] = [], database: FoodDatabase) {
        let state = MealState(estimate: estimate, corrections: corrections, database: database)
        self.corrections = corrections
        self.state = state
        recorded = nil
    }

    /// Meal detail's editor, over a recorded meal.
    public init(meal: RecordedMeal, id: UUID, store: MealStore) {
        let state = MealState(estimate: meal.estimate, corrections: meal.corrections, database: store.foodDatabase)
        corrections = meal.corrections
        self.state = state
        recorded = (id, store)
    }

    /// The review: the correction joins the unsaved list at once.
    public func apply(_ correction: Correction) {
        precondition(recorded == nil, "A recorded meal's corrections are written through append")
        take(correction)
    }

    /// Meal detail: the correction is written as it is made (10.1), and the state changes only when
    /// the write returns. A write that throws changes nothing here and is rethrown.
    public func append(_ correction: Correction) async throws {
        guard let recorded else { preconditionFailure("The review's corrections are applied, not written") }
        try await recorded.store.append(correction, to: recorded.id)
        take(correction)
    }

    private func take(_ correction: Correction) {
        corrections.append(correction)
        state.apply(correction)
    }
}
