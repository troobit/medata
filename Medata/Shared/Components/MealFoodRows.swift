import Estimation
import Records
import SwiftUI

/// A meal's food rows in their numbered order, added foods after the estimated ones, then `Add a
/// food` (estimation 9.4, 10.12, 11.1). A swipe on a row reveals `Remove`, or `Restore` on a removed
/// one (10.10, 10.2). The review and meal detail place it in their `List`.
struct MealFoodRows: View {
    let state: MealState
    let database: FoodDatabase
    /// The gram editor that is open.
    @Binding var editing: GramEditing?
    /// The row whose last correction could not be written, or the number an added food would have
    /// had (meal detail).
    var failed: Int?
    let change: (Change) -> Void
    /// Closes the gram editor and applies what was typed.
    let closeEditor: () -> Void
    let open: (MealRow) -> Void
    let addFood: () -> Void

    var body: some View {
        ForEach(state.rows.sorted { $0.number < $1.number }, id: \.number) { row in
            FoodRow(
                row: row, fraction: state.fraction, caption: state.caption(of: row),
                serving: row.current.food.flatMap(database.food)?.serving,
                volume: state.estimate.foods.first { $0.number == row.number }?.volume, step: state.stepGrams(of: row),
                grams: grams(of: row.number), failed: failed == row.number, change: change
            ) {
                open(row)
            } edit: {
                closeEditor()
                editing = GramEditing(row: row.number, in: state)
            } editingEnded: {
                // A row's field also loses the number pad to the editor opened on another row.
                if editing?.row == row.number { closeEditor() }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if row.removed {
                    Button("Restore") { change(.restore(row: row.number)) }
                } else {
                    Button("Remove", role: .destructive) { change(.remove(row: row.number)) }
                }
            }
        }
        Button("Add a food", systemImage: "plus", action: addFood)
            .accessibilityIdentifier("AddFood")
        // An added food that could not be written has no row to show it beneath.
        if let failed, !state.rows.contains(where: { $0.number == failed }) {
            Text(SaveButton.failureLine)
                .font(.metadata)
        }
    }

    private func grams(of number: Int) -> Binding<NumberEntry>? {
        guard let editing, editing.row == number else { return nil }
        return Binding { self.editing?.entry ?? editing.entry } set: { self.editing?.entry = $0 }
    }
}
