import Dosing
import Foundation
import Records

/// The insulin form: its fields and, for a new dose, the value it opens with and where that came
/// from (dosing section 8). A stored dose opens on its own value and is saved as any other edit;
/// nothing here then runs (dosing 8.5, 9.5).
@Observable
final class InsulinFormModel {
    let form: EntryFormModel<InsulinFields>
    /// The value the table gave, last chosen before the user changed it. A bolus is stored with the
    /// calculation behind it whatever its units (dosing 9.1).
    private(set) var opening: Opening?

    /// The table's sources; nil until they have been read, and for a stored dose.
    private var context: InsulinSheetContext?
    private let prefill: InsulinPrefill?
    private let services: EntryServices

    init(configuration: EntryConfiguration, services: EntryServices) {
        form = EntryFormModel(configuration: configuration, services: services)
        prefill = configuration.insulin
        self.services = services
    }

    /// Reads the sources and fills a new dose in, once. A form the user has already changed keeps
    /// what it holds, and one whose sources cannot be read stays empty.
    func fill() async {
        // A dictated dose keeps the units said and names no other source (voice 6.2).
        guard form.editing == nil, !form.isSpoken, context == nil, let context = await services.insulinContext(for: prefill) else { return }
        self.context = context
        let kind = context.initialKind
        form.open { $0 = InsulinFields(units: InsulinFields.units(chosen(for: kind)?.units), kind: kind) }
        opening = form.fields.kind.flatMap(chosen)
    }

    /// A switch of kind. The value and its source are chosen again until the user has changed the
    /// value, which is then kept (dosing 8.4).
    func select(_ kind: InsulinKind) {
        let chooses = !isChanged
        form.fields.kind = kind
        if chooses, let chosen = chosen(for: kind) {
            opening = chosen
            form.fields.units = InsulinFields.units(chosen.units)
        }
    }

    /// The line beneath the value. Nil for a stored dose, which names no source (dosing 8.5).
    var sourceLine: String? {
        guard form.editing == nil else { return nil }
        return isChanged ? Opening.noSource : opening?.sourceLine ?? Opening.noSource
    }

    /// The correction where its pill shows: on a new bolus, while the latest food is no source and
    /// nothing the correction is worked out from is absent, 0 U included (dosing 6.1).
    func shown(_ correction: DoseWorking?) -> DoseWorking? {
        guard let context, context.carbohydrate == nil, form.fields.kind == .bolus else { return nil }
        return correction.flatMap { $0.correction.absent.isEmpty ? $0 : nil }
    }

    /// Writes a new dose with its calculation and the scheduled dose it logs, or the edit of a stored
    /// one. A question it leaves goes to the shell (dosing 11.10).
    func save() async throws {
        guard form.editing == nil else {
            try await form.save()
            return
        }
        var adjust: Occurrence?
        if case .adjust(let occurrence) = prefill { adjust = occurrence }
        let (outcome, dose) = try await form.save { fields, time in
            guard let units = fields.units.scaled, let kind = fields.kind else { throw EntryError.outOfRange }
            let dose = NewInsulinDose(units: units, kind: kind, time: time)
            return (try await InsulinDoseSaver(schedules: services.schedules).save(dose, opening: opening, adjust: adjust), dose)
        }
        // The dose is stored by now; a failure to read it back leaves it unnoted, and is no failed save.
        if form.isSpoken, let stored = try? await services.stored(dose) {
            form.noteSpoken(.event(stored))
        }
        if case .ask(let question) = outcome {
            services.ask(question)
        }
    }

    // MARK: Private

    /// Whether the user has typed over the value the form opened with.
    private var isChanged: Bool { form.fields.units != InsulinFields.units(opening?.units) }

    /// A meal has no markers until estimation writes them.
    private func chosen(for kind: InsulinKind) -> Opening? {
        context?.opening(for: kind, markers: [], zone: .current)
    }
}
