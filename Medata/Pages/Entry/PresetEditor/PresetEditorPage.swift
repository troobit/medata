import Foundation
import Navigation
import Records
import SwiftUI

/// A preset being added, renamed or changed (records 4.1, 4.4).
@Observable
final class PresetEditor {
    var name: String
    var amount: CarbohydrateAmount
    let isNew: Bool
    private let id: UUID
    private let openingName: String
    private let openingAmount: CarbohydrateAmount
    private let presets: Presets

    init(preset: Preset?, presets: Presets) {
        id = preset?.id ?? UUID()
        isNew = preset == nil
        let name = preset?.name ?? ""
        let amount = preset.map(CarbohydrateAmount.init(preset:)) ?? CarbohydrateAmount()
        self.name = name
        self.amount = amount
        openingName = name
        openingAmount = amount
        self.presets = presets
    }

    var holdsWork: Bool { name != openingName || amount != openingAmount }
    var canSave: Bool { amount.preset(id: id, name: name).flatMap { try? Presets.validated($0) } != nil }

    func save() throws {
        guard let preset = amount.preset(id: id, name: name) else { throw EntryError.outOfRange }
        try presets.save(preset)
    }
}

/// `CarbohydrateAmountForm` with a name field, presented over the preset list (records design, Presets).
struct PresetEditorPage: View {
    @State private var model: PresetEditor
    @Environment(AppRouter.self) private var router

    init(preset: Preset?, presets: Presets) {
        _model = State(initialValue: PresetEditor(preset: preset, presets: presets))
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $model.name)
                    .accessibilityIdentifier("PresetName")
            }
            CarbohydrateAmountForm(amount: $model.amount)
        }
        .accessibilityIdentifier("PresetEditor")
        .navigationTitle(model.isNew ? "New preset" : "Preset")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                CloseButton()
                    .accessibilityIdentifier("PresetEditorClose")
            }
        }
        .entrySaveBar {
            SaveButton("Save preset") { try model.save() }
                .disabled(!model.canSave)
        }
        .onChange(of: model.holdsWork, initial: true) {
            router.setHoldsWork(model.holdsWork, for: .pageSheet("PresetEditor"))
        }
    }
}
