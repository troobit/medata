import Foundation
import Navigation
import Records
import SwiftUI
import UIKit

/// The preset list: carbohydrate mode as it opens (records 3.1, 4).
@Observable
final class PresetList {
    private(set) var presets: [Preset] = []
    /// Shown only where the opener set a time (4.3).
    var time: EntryTime?
    /// Disables every row while one preset's write runs (platform 6.15).
    let action = SaveAction()
    private let context: EntryContext

    init(time: Date?, context: EntryContext) {
        self.time = time.map { EntryTime(fixed: $0, now: context.now()) }
        self.context = context
        reload()
    }

    var holdsWork: Bool { time?.touched ?? false }

    func reload() {
        presets = context.presets.all()
    }

    /// Writes one intake marked `quick add` with the preset's values, at this instant or at the
    /// opener's time (4.3).
    func write(_ preset: Preset) async throws {
        let now = context.now()
        let draft = try HandEntry.intake(
            carbs: preset.carbs, protein: preset.protein, fat: preset.fat, alcohol: preset.alcohol, mark: HandEntry.quickAdd,
            time: time?.saved(now: now) ?? now, now: now
        )
        let log = context.log
        let event = try await context.write { try log.insert(draft, in: $0) }
        context.carbohydrateSaved(event)
    }

    func delete(_ preset: Preset) {
        context.presets.delete(preset.id)
    }
}

struct IntakePage: View {
    @State private var model: PresetList
    @State private var isEditing = false
    @State private var showsEditor = false
    /// The preset the editor opens on; nil for a new one.
    @State private var edited: Preset?
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    private let context: EntryContext
    private let reportWork: (Bool) -> Void

    init(time: Date?, context: EntryContext, reportWork: @escaping (Bool) -> Void) {
        _model = State(initialValue: PresetList(time: time, context: context))
        self.context = context
        self.reportWork = reportWork
    }

    var body: some View {
        List {
            if let time = model.time {
                Section {
                    EntryTimeRow(time: Binding { model.time ?? time } set: { model.time = $0 })
                }
            }
            Section {
                ForEach(model.presets) { preset in
                    row(preset)
                }
            } footer: {
                if model.action.failed {
                    Text(SaveButton.failureLine)
                }
            }
            Section {
                Button("Enter amount") { router.setEntryMode(.carbohydrate) }
                    .accessibilityIdentifier("EnterAmount")
            }
        }
        .accessibilityIdentifier("EntryPage-intake")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(isEditing ? "Done" : "Edit") { isEditing.toggle() }
                    .accessibilityIdentifier("PresetsEdit")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Add preset", systemImage: "plus") { openEditor(nil) }
                    .accessibilityIdentifier("PresetsAdd")
            }
        }
        .pageSheet("PresetEditor", isPresented: $showsEditor) {
            NavigationStack {
                PresetEditorPage(preset: edited, presets: context.presets)
            }
        }
        .task {
            for await _ in context.presets.changes() {
                model.reload()
            }
        }
        .onChange(of: model.holdsWork, initial: true) { reportWork(model.holdsWork) }
    }

    /// A tap writes the preset and closes the sheet once the write succeeds; while editing, it opens
    /// the preset in the editor instead (4.3, 4.4).
    private func row(_ preset: Preset) -> some View {
        Button {
            if isEditing {
                openEditor(preset)
            } else {
                write(preset)
            }
        } label: {
            LabeledContent(preset.name, value: EventText.amount(carbs: preset.carbs, alcohol: preset.alcohol))
        }
        .disabled(model.action.isSaving)
        .swipeActions(allowsFullSwipe: false) {
            Button("Delete", role: .destructive) { model.delete(preset) }
        }
    }

    private func openEditor(_ preset: Preset?) {
        edited = preset
        showsEditor = true
    }

    private func write(_ preset: Preset) {
        Task {
            await model.action.run {
                try await model.write(preset)
            } feedback: {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } dismiss: {
                dismiss()
            }
        }
    }
}
