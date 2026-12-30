import Foundation
import Observation

/// The model behind the review and meal detail: a meal's state and the corrections that give it.
@Observable
@MainActor
public final class MealEditor {
    public private(set) var state: MealState
    public private(set) var corrections: [Correction]
    private let database: FoodDatabase
    /// On meal detail, the write the corrections go through first (10.1).
    private let write: (([Correction]) throws -> Void)?

    public init(estimate: Estimate, corrections: [Correction] = [], database: FoodDatabase) {
        self.corrections = corrections
        self.database = database
        write = nil
        state = MealState(estimate: estimate, corrections: corrections, database: database)
    }

    /// For meal detail: each correction is written to the recorded meal as it is made.
    public init(meal: RecordedMeal, store: MealStore, database: FoodDatabase) {
        corrections = meal.corrections
        self.database = database
        write = { try store.append($0, to: meal.id) }
        state = MealState(estimate: meal.estimate, corrections: meal.corrections, database: database)
    }

    /// Takes the review's draft again after a remote answer was applied to it, which adds the
    /// model's correction and sets the tier.
    public func take(_ draft: MealDraft) {
        corrections = draft.corrections
        state = MealState(estimate: draft.estimate, corrections: draft.corrections, database: database)
    }

    /// Takes the recorded meal again after a correction made on another surface, such as the same
    /// meal's detail on the other tab (11.3). A value read before this editor's own latest write
    /// holds a prefix of its corrections and is passed over.
    public func take(_ meal: RecordedMeal) {
        guard !corrections.map(\.id).starts(with: meal.corrections.map(\.id)) else { return }
        corrections = meal.corrections
        state = MealState(estimate: meal.estimate, corrections: meal.corrections, database: database)
    }

    /// The state as it would be after further changes by the user, which are not applied: what a page
    /// shows while grams are being typed (10.8).
    public func state(with changes: [Change]) -> MealState {
        guard !changes.isEmpty else { return state }
        return MealState(estimate: state.estimate, corrections: corrections + changes.map { Correction(change: $0) }, database: database)
    }

    /// Appends the corrections of one action, one for each part of a merged row (10.18); the state
    /// is folded again from the estimate, so nothing is updated in place. On meal detail they are
    /// written first, together, and a write that throws leaves the state as it was.
    public func apply(_ added: [Correction]) throws {
        try write?(added)
        corrections += added
        state = MealState(estimate: state.estimate, corrections: corrections, database: database)
    }
}
