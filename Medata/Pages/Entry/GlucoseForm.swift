import Foundation
import Records
import SwiftUI

/// Glucose mode: a new meter reading, or a stored one being changed (records 6, 8).
@Observable
final class GlucoseEntry {
    var value: NumberEntry
    var time: EntryTime
    let editing: Reading?
    private let opening: NumberEntry
    private let context: EntryContext

    init(editing: Reading?, time: Date?, context: EntryContext) {
        let value = NumberEntry(
            decimals: 1, maximum: HandEntry.glucoseTenths.upperBound, prefilled: editing.map { Int(($0.value * 10).rounded()) }
        )
        self.value = value
        opening = value
        self.time = EntryTime(fixed: editing?.time ?? time, now: context.now())
        self.editing = editing
        self.context = context
    }

    var holdsWork: Bool { value != opening || time.touched }
    var canSave: Bool { (try? draft()) != nil }
    var saveLabel: String { EventText.saveLabel(glucose: value.value) }

    /// Writes a `bgl` reading marked `manual`, or changes the one being edited (6.2, 8.2).
    func save() async throws {
        let draft = try draft()
        let log = context.log
        if let editing {
            let edited = HandEntry.edit(editing, to: draft)
            try await context.write { try log.update(edited, in: $0) }
        } else {
            _ = try await context.write { try log.insert([draft], in: $0) }
        }
    }

    private func draft() throws -> ReadingDraft {
        guard let value = value.value else { throw EntryError.outOfRange }
        let now = context.now()
        return try HandEntry.glucose(value: value, time: time.saved(now: now), now: now)
    }
}

struct GlucoseForm: View {
    @State private var model: GlucoseEntry
    private let reportWork: (Bool) -> Void

    init(editing: Reading?, time: Date?, context: EntryContext, reportWork: @escaping (Bool) -> Void) {
        _model = State(initialValue: GlucoseEntry(editing: editing, time: time, context: context))
        self.reportWork = reportWork
    }

    var body: some View {
        Form {
            Section {
                NumberField("Glucose", unit: "mmol/L", entry: $model.value, focusOnAppear: true)
                    .accessibilityIdentifier("GlucoseValue")
            }
            Section {
                EntryTimeRow(time: $model.time)
            }
        }
        .accessibilityIdentifier("EntryPage-glucose")
        .entrySaveBar {
            SaveButton(model.saveLabel) { try await model.save() }
                .disabled(!model.canSave)
        }
        .onChange(of: model.holdsWork, initial: true) { reportWork(model.holdsWork) }
    }
}
