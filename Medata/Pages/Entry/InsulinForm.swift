import Foundation
import Records
import SwiftUI

/// Insulin mode: a new dose, or a stored one being changed (records 5, 8).
@Observable
final class InsulinEntry {
    var units: NumberEntry
    var kind: String
    var time: EntryTime
    let editing: Event?
    private let openingUnits: NumberEntry
    private let openingKind: String
    private let context: EntryContext

    /// `opening` is the units the sheet opens with, replaced by the first digit typed (2.4); dosing
    /// supplies it, and until it does a new dose opens empty.
    init(editing: Event?, opening: Int?, time: Date?, context: EntryContext) {
        let units = NumberEntry(
            decimals: 0, maximum: HandEntry.units.upperBound, prefilled: editing?.value.map { Int($0.rounded()) } ?? opening
        )
        let kind = editing?.kind ?? "bolus"
        self.units = units
        openingUnits = units
        self.kind = kind
        openingKind = kind
        self.time = EntryTime(fixed: editing?.time ?? time, now: context.now())
        self.editing = editing
        self.context = context
    }

    var holdsWork: Bool { units != openingUnits || kind != openingKind || time.touched }
    var canSave: Bool { (try? draft()) != nil }
    var saveLabel: String { EventText.saveLabel(units: units.scaled, kind: kind) }

    /// Writes the dose with the product name set for its kind, or changes the one being edited,
    /// whose product changes only with its kind (5.2, 8.4).
    func save() async throws {
        let draft = try draft()
        let log = context.log
        if let editing {
            let edited = HandEntry.edit(editing, to: draft)
            try await context.write { try log.update(edited, in: $0) }
        } else {
            _ = try await context.write { try log.insert(draft, in: $0) }
        }
    }

    private func draft() throws -> EventDraft {
        guard let units = units.scaled else { throw EntryError.outOfRange }
        let now = context.now()
        return try HandEntry.insulin(units: units, kind: kind, product: context.product(kind), time: time.saved(now: now), now: now)
    }
}

struct InsulinForm: View {
    @State private var model: InsulinEntry
    private let reportWork: (Bool) -> Void

    init(editing: Event?, time: Date?, context: EntryContext, reportWork: @escaping (Bool) -> Void) {
        _model = State(initialValue: InsulinEntry(editing: editing, opening: nil, time: time, context: context))
        self.reportWork = reportWork
    }

    var body: some View {
        Form {
            Section {
                NumberField("Insulin", unit: "U", entry: $model.units, focusOnAppear: true)
                    .accessibilityIdentifier("InsulinUnits")
                Picker("Kind", selection: $model.kind) {
                    ForEach(HandEntry.insulinKinds, id: \.self) { kind in
                        Text(EventText.insulinKind(kind)).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("InsulinKind")
            }
            Section {
                EntryTimeRow(time: $model.time)
            }
        }
        .accessibilityIdentifier("EntryPage-insulin")
        .entrySaveBar {
            SaveButton(model.saveLabel) { try await model.save() }
                .disabled(!model.canSave)
        }
        .onChange(of: model.holdsWork, initial: true) { reportWork(model.holdsWork) }
    }
}
