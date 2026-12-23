import Estimation
import Records

/// The gram editor open on a meal page (estimation 10.8): a row and what is typed for it. The page
/// holds it, so its figures follow the typing, and `Record` or any other change takes what was
/// typed whether or not the number pad was closed.
nonisolated struct GramEditing {
    /// The row's number.
    let row: Int
    var entry: NumberEntry
    /// The whole grams the editor opened with.
    private let opened: Int?

    /// Opens on a row with the grams it shows.
    init(row number: Int, in state: MealState) {
        row = number
        opened = state.rows.first { $0.number == number }.flatMap(state.amount).map(MealText.whole)
        entry = NumberEntry(decimals: 0, maximum: Int(MealState.amountRange.upperBound), prefilled: opened)
    }

    /// What was typed; nil while the field is untouched, is empty or holds what it opened with.
    var change: Change? {
        guard let typed = entry.scaled, typed != opened else { return nil }
        return .amount(row: row, grams: Double(typed))
    }
}

nonisolated extension GramEditing? {
    /// Closes the editor and gives the change it held.
    mutating func close() -> Change? {
        defer { self = nil }
        return self?.change
    }
}
