import Foundation
import Records
import SwiftUI
import UIKit

/// The amount form of carbohydrate mode: a new intake, or a stored one being changed (records 3.2–3.4, 8).
@Observable
final class CarbohydrateEntry {
    var amount: CarbohydrateAmount
    var time: EntryTime
    let editing: Event?
    private let opening: CarbohydrateAmount
    private let context: EntryContext

    init(editing: Event?, time: Date?, context: EntryContext) {
        let amount = editing.map(CarbohydrateAmount.init(intake:)) ?? CarbohydrateAmount()
        self.amount = amount
        opening = amount
        self.time = EntryTime(fixed: editing?.time ?? time, now: context.now())
        self.editing = editing
        self.context = context
    }

    var holdsWork: Bool { amount != opening || time.touched }
    var canSave: Bool { (try? draft()) != nil }
    var saveLabel: String { amount.saveLabel }
    var presetLabel: String { EventText.saveAndAddPresetLabel(carbs: amount.carbs.scaled, alcohol: amount.alcohol.value) }

    /// Whether `Save and add preset` can save these values as a preset called `name` (4.1).
    func canAddPreset(named name: String) -> Bool {
        canSave && amount.preset(id: UUID(), name: name).flatMap { try? Presets.validated($0) } != nil
    }

    /// Writes the intake marked `manual`, or changes the one being edited, keeping its mark (3.3, 8.2).
    func save() async throws {
        let event = try await write()
        if editing == nil {
            context.carbohydrateSaved(event)
        }
    }

    /// Writes the intake and, once that has committed, saves a preset of the same values. A failed
    /// write saves no preset (3.4).
    func saveAndAddPreset(named name: String) async throws {
        let event = try await write()
        if let preset = amount.preset(id: UUID(), name: name) {
            try context.presets.save(preset)
        }
        context.carbohydrateSaved(event)
    }

    private func draft() throws -> EventDraft {
        let now = context.now()
        return try amount.intake(mark: editing?.mark ?? HandEntry.manual, time: time.saved(now: now), now: now)
    }

    private func write() async throws -> Event {
        let draft = try draft()
        let log = context.log
        guard let editing else {
            return try await context.write { try log.insert(draft, in: $0) }
        }
        let edited = HandEntry.edit(editing, to: draft)
        try await context.write { try log.update(edited, in: $0) }
        return edited
    }
}

struct CarbohydrateForm: View {
    @State private var model: CarbohydrateEntry
    @State private var asksPresetName = false
    @State private var presetName = ""
    @State private var presetAction = SaveAction()
    @Environment(\.dismiss) private var dismiss
    private let reportWork: (Bool) -> Void

    init(editing: Event?, time: Date?, context: EntryContext, reportWork: @escaping (Bool) -> Void) {
        _model = State(initialValue: CarbohydrateEntry(editing: editing, time: time, context: context))
        self.reportWork = reportWork
    }

    var body: some View {
        Form {
            CarbohydrateAmountForm(amount: $model.amount, focusOnAppear: true)
            Section {
                EntryTimeRow(time: $model.time)
            }
        }
        .accessibilityIdentifier("EntryPage-carbohydrate")
        .entrySaveBar {
            SaveButton(model.saveLabel) { try await model.save() }
                .disabled(!model.canSave)
            if model.editing == nil {
                addPresetButton
            }
        }
        .alert("Add preset", isPresented: $asksPresetName) {
            TextField("Name", text: $presetName)
            Button("Save") { saveAndAddPreset() }
                .disabled(!model.canAddPreset(named: presetName))
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: model.holdsWork, initial: true) { reportWork(model.holdsWork) }
    }

    /// The second action, which also saves a preset of these values, asking only for its name (3.4).
    @ViewBuilder
    private var addPresetButton: some View {
        Button(model.presetLabel) {
            presetName = ""
            asksPresetName = true
        }
        .buttonStyle(.wide)
        .disabled(!model.canSave || presetAction.isSaving)
        .accessibilityIdentifier("EntrySaveAndAddPreset")
        if presetAction.failed {
            Text(SaveButton.failureLine)
        }
    }

    private func saveAndAddPreset() {
        let name = presetName
        Task {
            await presetAction.run {
                try await model.saveAndAddPreset(named: name)
            } feedback: {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } dismiss: {
                dismiss()
            }
        }
    }
}
