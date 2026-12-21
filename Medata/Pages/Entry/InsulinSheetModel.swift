import Dosing
import Foundation
import Records

/// The insulin form with what dosing gives it (dosing section 8): the value a new dose opens on,
/// the line that names its source, and the save that keeps the calculation behind it (9.1).
@Observable
final class InsulinSheetModel {
    let form: EntryFormModel<InsulinFields>
    /// What the sheet opened with, read once (decision Q7). Nil for an edit and until it is read.
    private(set) var context: InsulinSheetContext?
    /// The opening last chosen. It is kept once the user changes the value, since a bolus saved
    /// from a sheet that opened on a calculation keeps it whatever units are saved (9.1).
    private(set) var opening: Opening?

    /// What the form held when its opening value was last chosen.
    private var chosen: InsulinFields?
    /// Whether the user has changed the value.
    private var changed = false
    private let prefill: InsulinPrefill?
    private let services: EntryServices

    init(configuration: EntryConfiguration, services: EntryServices) {
        form = EntryFormModel(configuration: configuration, services: services)
        prefill = configuration.insulin
        self.services = services
    }

    /// A stored dose opened for editing gets nothing from dosing (8.5, 9.5).
    var isNew: Bool { form.editing == nil }

    var savesThroughDosing: Bool { isNew && services.saveInsulin != nil }

    /// The line beneath the value: the source of the opening value, `U` once the value has been
    /// changed (8.4), and none for an edit (8.5).
    var sourceLine: String? {
        guard isNew else { return nil }
        return changed ? Opening.plainLine : opening?.sourceLine
    }

    /// Whether the form shows the correction as a pill where it has one: a new bolus while no
    /// carbohydrate source applies (6.1).
    var offersCorrection: Bool {
        guard isNew, form.fields.kind == .bolus, let context else { return false }
        return context.carbohydrate == nil
    }

    /// Reads the context as the form appears and opens on its value, unless the user has
    /// already typed one.
    func load() async {
        guard isNew, context == nil, let read = services.insulinSheet, let context = try? await read(prefill) else { return }
        self.context = context
        fieldsChanged()
        guard !changed else { return }
        // A kind the user has already switched to is kept.
        choose(form.fields.kind == .bolus ? context.initialKind : form.fields.kind, from: context)
    }

    /// The form's fields changed. A switch of kind before the value is changed chooses value and
    /// source again; once the value has been changed a switch keeps it (8.4).
    func fieldsChanged() {
        guard isNew, !changed else { return }
        let fields = form.fields
        guard let chosen else {
            changed = fields.units.scaled != nil
            return
        }
        if fields.units != chosen.units {
            changed = true
        } else if fields.kind != chosen.kind, let context {
            choose(fields.kind, from: context)
        }
    }

    /// Saves a new dose through dosing, with the opening the sheet chose and the
    /// occurrence `Adjust` opened the sheet for (9.1, 11.6).
    func save() async throws {
        guard isNew, let write = services.saveInsulin else {
            try await form.save()
            return
        }
        let opening = opening, adjust = context?.adjust
        try await form.save { fields, time in
            guard let units = fields.units.scaled else { throw EntryError.outOfRange }
            try await write(NewInsulinDose(units: units, kind: fields.kind, time: time), opening, adjust)
        }
    }

    private func choose(_ kind: InsulinKind, from context: InsulinSheetContext) {
        let opening = context.opening(for: kind)
        let fields = InsulinFields(
            units: NumberEntry(decimals: 0, maximum: HandEntry.units.upperBound, prefilled: opening.units), kind: kind
        )
        self.opening = opening
        chosen = fields
        form.reopen(with: fields)
    }
}
