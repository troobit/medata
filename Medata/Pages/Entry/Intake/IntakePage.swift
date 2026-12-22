import Records
import SwiftUI

/// The preset list the carbohydrate mode opens on (records 3.1, 4.2–4.4). A tap on a preset
/// writes it and closes the sheet; `Edit` turns a tap into opening the preset in the editor, `+`
/// opens the editor empty and a swipe deletes.
struct IntakePage: View {
    private let services: EntryServices
    /// Given the time the list shows, or nil where it shows none.
    private let enterAmount: (Date?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var model: IntakeModel
    @State private var action = SaveAction()
    @State private var editsPresets = false
    @State private var showsEditor = false
    @State private var edited: Preset?

    init(configuration: EntryConfiguration, services: EntryServices, enterAmount: @escaping (Date?) -> Void) {
        self.services = services
        self.enterAmount = enterAmount
        _model = State(initialValue: IntakeModel(configuration: configuration, services: services))
    }

    var body: some View {
        List {
            if model.showsTime {
                EntryTimeRow(time: model.time, pick: model.pick)
            }
            Section {
                ForEach(model.presets) { preset in
                    Button { tap(preset) } label: {
                        LabeledContent(preset.name, value: EventText.intakeAmount(carbs: preset.carbs, alcohol: preset.alcohol))
                    }
                    .accessibilityIdentifier("Preset.\(preset.name)")
                }
                .onDelete { offsets in
                    offsets.map { model.presets[$0] }.forEach(model.delete)
                }
                .disabled(action.isSaving)
            }
            Section {
                Button("Enter amount") { enterAmount(model.showsTime ? model.time.picked : nil) }
                    .accessibilityIdentifier("EnterAmount")
                if action.failed {
                    Text(SaveButton.failureLine)
                }
            }
        }
        .accessibilityIdentifier("EntryPage.intake")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(editsPresets ? "Done" : "Edit") { editsPresets.toggle() }
                    .accessibilityIdentifier("PresetsEdit")
                Button("Add preset", systemImage: "plus") { openEditor(nil) }
                    .accessibilityIdentifier("PresetsAdd")
            }
        }
        .pageSheet(PresetEditorPage.sheetName, isPresented: $showsEditor) {
            NavigationStack {
                PresetEditorPage(preset: edited, presets: services.presets)
            }
        }
        .task {
            for await _ in services.presets.changes() {
                model.reload()
            }
        }
    }

    private func tap(_ preset: Preset) {
        if editsPresets {
            openEditor(preset)
        } else {
            Task { await add(preset) }
        }
    }

    private func openEditor(_ preset: Preset?) {
        edited = preset
        showsEditor = true
    }

    /// Success feedback and the close follow the write, as for the save control (platform 6.15);
    /// a throw leaves the sheet open with `Couldn't save` under the list (6.16).
    private func add(_ preset: Preset) async {
        await action.run {
            await services.afterCarbohydrateSave(try await model.add(preset))
        } feedback: {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } dismiss: {
            dismiss()
        }
    }
}
