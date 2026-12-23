import Navigation
import Records
import SwiftUI
import Tokens

/// The preset editor (records 4.4): the carbohydrate-amount form with a name field, in a sheet
/// from the preset list.
struct PresetEditorPage: View {
    static let sheetName = "PresetEditor"

    @Environment(AppRouter.self) private var router
    @State private var model: PresetEditorModel

    init(preset: Preset?, presets: Presets) {
        _model = State(initialValue: PresetEditorModel(preset: preset, presets: presets))
    }

    var body: some View {
        List {
            Section {
                TextField("Name", text: $model.name)
                    .accessibilityIdentifier("PresetName")
            }
            Section {
                CarbohydrateAmountForm(amount: $model.amount)
            }
        }
        .accessibilityIdentifier("PresetEditorPage")
        .noteScreen("Entry/PresetEditor")
        .navigationTitle(model.isNew ? "New preset" : "Preset")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                CloseButton()
                    .accessibilityIdentifier("PresetEditorClose")
            }
        }
        .safeAreaInset(edge: .bottom) {
            SaveButton("Save preset") { try model.save() }
                .disabled(!model.canSave)
                .accessibilityIdentifier("PresetSave")
                .padding(Spacing.m)
        }
        .onChange(of: model.holdsWork, initial: true) {
            router.setHoldsWork(model.holdsWork, for: .pageSheet(Self.sheetName))
        }
    }
}
