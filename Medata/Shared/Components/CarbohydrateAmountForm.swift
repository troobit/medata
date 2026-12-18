import Foundation
import Records
import SwiftUI

/// The fields of a carbohydrate entry and of a preset: carbohydrate, and optional protein, fat
/// and alcohol (records 3.2, 4.1). An empty macro stays nil; a typed `0` is zero.
struct CarbohydrateAmount: Equatable {
    var carbs = NumberEntry(decimals: 0, maximum: HandEntry.carbohydrate.upperBound)
    var protein = NumberEntry(decimals: 0, maximum: HandEntry.macro.upperBound)
    var fat = NumberEntry(decimals: 0, maximum: HandEntry.macro.upperBound)
    var alcohol = NumberEntry(decimals: 1, maximum: HandEntry.alcoholTenths.upperBound)

    init() {}

    /// Opens with these values in place, each replaced by the first digit typed into it (2.4).
    init(carbs: Int, protein: Int?, fat: Int?, alcohol: Double?) {
        self.carbs = NumberEntry(decimals: 0, maximum: HandEntry.carbohydrate.upperBound, prefilled: carbs)
        self.protein = NumberEntry(decimals: 0, maximum: HandEntry.macro.upperBound, prefilled: protein)
        self.fat = NumberEntry(decimals: 0, maximum: HandEntry.macro.upperBound, prefilled: fat)
        self.alcohol = NumberEntry(
            decimals: 1, maximum: HandEntry.alcoholTenths.upperBound, prefilled: alcohol.map { Int(($0 * 10).rounded()) }
        )
    }

    /// A stored intake's values (8.1).
    init(intake event: Event) {
        let grams = { (key: String) in event.detail[key]?.number.map { Int($0.rounded()) } }
        self.init(
            carbs: Int((event.value ?? 0).rounded()), protein: grams("protein_g"), fat: grams("fat_g"),
            alcohol: event.detail["alcohol_std"]?.number
        )
    }

    init(preset: Preset) {
        self.init(carbs: preset.carbs, protein: preset.protein, fat: preset.fat, alcohol: preset.alcohol)
    }

    /// The intake these values give; throws `EntryError.outOfRange` where `HandEntry` refuses them
    /// or carbohydrate is empty.
    func intake(mark: String, time: Date, now: Date) throws -> EventDraft {
        guard let grams = carbs.scaled else { throw EntryError.outOfRange }
        return try HandEntry.intake(
            carbs: grams, protein: protein.scaled, fat: fat.scaled, alcohol: alcohol.value, mark: mark, time: time, now: now
        )
    }

    /// The preset these values give under `name`, or nil while carbohydrate is empty.
    func preset(id: UUID, name: String) -> Preset? {
        carbs.scaled.map { Preset(id: id, name: name, carbs: $0, protein: protein.scaled, fat: fat.scaled, alcohol: alcohol.value) }
    }

    var saveLabel: String {
        EventText.saveLabel(carbs: carbs.scaled, alcohol: alcohol.value)
    }
}

/// The four amount fields, as one section of a form (records 3.2; `visual/components.md`,
/// Carbohydrate-amount form).
struct CarbohydrateAmountForm: View {
    @Binding var amount: CarbohydrateAmount
    /// Shows the number pad on the carbohydrate field as the form appears.
    var focusOnAppear = false

    var body: some View {
        Section {
            NumberField("Carbohydrate", unit: "g", entry: $amount.carbs, focusOnAppear: focusOnAppear)
                .accessibilityIdentifier("AmountCarbs")
            NumberField("Protein", unit: "g", entry: $amount.protein)
                .accessibilityIdentifier("AmountProtein")
            NumberField("Fat", unit: "g", entry: $amount.fat)
                .accessibilityIdentifier("AmountFat")
            NumberField("Alcohol", unit: "std", entry: $amount.alcohol)
                .accessibilityIdentifier("AmountAlcohol")
        }
    }
}
