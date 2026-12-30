import Estimation
import Records

/// The gram editor open on a meal page (estimation 10.8, 10.18): a shown row, the meal as the editor
/// opened, and what is typed. The page holds it, so its figures follow the typing, and `Record` or any
/// other change takes what was typed whether or not the number pad was closed.
nonisolated struct GramEditing {
    var entry: NumberEntry
    private let shown: MealState.ShownRow
    /// What is typed is shared among the parts as they were here, so a digit typed on the way to a
    /// number does not change their proportions.
    private let state: MealState
    /// The whole grams the editor opened with.
    private let opened: Int?

    /// The shown row's number.
    var row: Int { shown.number }

    /// Opens on the shown row that holds a row, with the grams it shows; nil where there is no such row.
    init?(row number: Int, in state: MealState) {
        guard let shown = state.shown(holding: number) else { return nil }
        self.shown = shown
        self.state = state
        opened = state.amount(of: shown).map(MealText.whole)
        entry = NumberEntry(decimals: 0, maximum: Int(MealState.amountRange.upperBound), prefilled: opened)
    }

    /// What was typed, as an amount for each part; none while the field is untouched, is empty or
    /// holds what it opened with.
    var changes: [Change] {
        guard let typed = entry.scaled, typed != opened else { return [] }
        return state.amounts(Double(typed), of: shown)
    }
}

nonisolated extension GramEditing? {
    /// Closes the editor and gives the changes it held.
    mutating func close() -> [Change] {
        defer { self = nil }
        return self?.changes ?? []
    }
}
