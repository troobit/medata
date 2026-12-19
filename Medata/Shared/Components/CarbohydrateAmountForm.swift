import Records
import SwiftUI

/// What the carbohydrate-amount form holds: one number field for each amount of records 3.2.
/// An empty field is absent, which is not a typed `0`.
struct CarbohydrateAmount: Equatable {
    var carbs = NumberEntry(decimals: 0, maximum: HandEntry.carbs.upperBound)
    var protein = NumberEntry(decimals: 0, maximum: HandEntry.macro.upperBound)
    var fat = NumberEntry(decimals: 0, maximum: HandEntry.macro.upperBound)
    /// Standard drinks, to one decimal place.
    var alcohol = NumberEntry(decimals: 1, maximum: HandEntry.alcoholTenths.upperBound)

    init() {}

    /// Filled with stored amounts, each of which the first key typed in its field replaces (2.4).
    init(carbs: Int?, protein: Int?, fat: Int?, alcohol: Double?) {
        self.carbs = NumberEntry(decimals: 0, maximum: HandEntry.carbs.upperBound, prefilled: carbs)
        self.protein = NumberEntry(decimals: 0, maximum: HandEntry.macro.upperBound, prefilled: protein)
        self.fat = NumberEntry(decimals: 0, maximum: HandEntry.macro.upperBound, prefilled: fat)
        self.alcohol = NumberEntry(
            decimals: 1, maximum: HandEntry.alcoholTenths.upperBound, prefilled: alcohol.map { Int(($0 * 10).rounded()) }
        )
    }
}

/// The rows of the carbohydrate-amount form, shared by the entry sheet's carbohydrate mode and
/// the preset editor (`visual/components.md`, Carbohydrate-amount form). Place it in a `List`.
struct CarbohydrateAmountForm: View {
    @Binding var amount: CarbohydrateAmount
    /// Whether the carbohydrate field takes the number pad as the form appears.
    var focusedOnAppear = false

    var body: some View {
        NumberField("Carbohydrate", entry: $amount.carbs, unit: "g", focusedOnAppear: focusedOnAppear)
            .accessibilityIdentifier("EntryField.carbs")
        NumberField("Protein", entry: $amount.protein, unit: "g")
            .accessibilityIdentifier("EntryField.protein")
        NumberField("Fat", entry: $amount.fat, unit: "g")
            .accessibilityIdentifier("EntryField.fat")
        NumberField("Alcohol", entry: $amount.alcohol, unit: "std")
            .accessibilityIdentifier("EntryField.alcohol")
    }
}
