import Estimation
import Records

/// The gram editor open on a meal page (estimation 10.8). The page holds it, not the row, so what is
/// typed shows in the page's figures as it is typed, and `Record` or any other change writes it first
/// whether or not the number pad was closed.
struct GramEditing {
    /// The row's number.
    let row: Int
    var entry: NumberEntry
    /// The whole grams the editor opened with.
    private let opened: Int?

    /// The editor for a row, holding the grams it shows.
    init(row number: Int, in state: MealState) {
        row = number
        opened = state.rows.first { $0.number == number }?.amount(state.fraction).map(MealFormat.whole)
        entry = NumberEntry(decimals: 0, maximum: Int(MealState.maximumGrams), prefilled: opened)
    }

    /// The change typed so far; nil while the field is empty or holds what it opened with.
    var change: Change? {
        guard let typed = entry.scaled, typed != opened else { return nil }
        return .amount(row: row, grams: Double(typed))
    }
}

extension GramEditing? {
    /// Closes the editor and gives the change it held.
    mutating func close() -> Change? {
        defer { self = nil }
        return self?.change
    }
}
