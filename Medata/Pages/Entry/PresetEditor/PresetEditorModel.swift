import Foundation
import Records

/// The preset editor, apart from its view (records 4.4): a name and the carbohydrate amounts.
@Observable
final class PresetEditorModel {
    var name: String
    var amount: CarbohydrateAmount
    let isNew: Bool

    private let id: UUID
    private let openingName: String
    private let openingAmount: CarbohydrateAmount
    private let presets: Presets
    private var saved = false

    /// `preset` is the one to change; nil makes a new one.
    init(preset: Preset?, presets: Presets) {
        self.presets = presets
        isNew = preset == nil
        id = preset?.id ?? UUID()
        let amount = preset.map {
            CarbohydrateAmount(carbs: $0.carbs, protein: $0.protein, fat: $0.fat, alcohol: $0.alcohol)
        } ?? CarbohydrateAmount()
        name = preset?.name ?? ""
        self.amount = amount
        openingName = preset?.name ?? ""
        openingAmount = amount
    }

    /// What a save would store; nil while the name or an amount is not a preset's (4.1).
    var preset: Preset? {
        guard let carbs = amount.carbs.scaled else { return nil }
        return try? Presets.validated(Preset(
            id: id, name: name, carbs: carbs, protein: amount.protein.scaled, fat: amount.fat.scaled,
            alcohol: amount.alcohol.value
        ))
    }

    var canSave: Bool { preset != nil }

    var holdsWork: Bool { !saved && (name != openingName || amount != openingAmount) }

    func save() throws {
        guard let preset else { throw EntryError.outOfRange }
        try presets.save(preset)
        saved = true
    }
}
