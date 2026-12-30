import Dosing
import Foundation
import Records
import Voice

/// The time of the record a form is about to save (records 2.2, 8.2).
struct EntryTime: Equatable {
    /// What the time control shows.
    private(set) var picked: Date
    /// Whether the user has set the time.
    private(set) var touched = false
    /// The stored time of the record being edited, the time said, or the time the opener set.
    private let fixed: Date?

    init(fixed: Date?, now: Date) {
        self.fixed = fixed
        picked = fixed ?? now
    }

    mutating func pick(_ date: Date) {
        picked = date
        touched = true
    }

    /// The time to store: the one the user set, else the fixed one, else the moment of saving.
    func saved(now: Date) -> Date {
        touched ? picked : fixed ?? now
    }
}

/// What the insulin form holds.
struct InsulinFields: Equatable {
    var units: NumberEntry
    /// Nil until the user chooses, where a dictated dose named none (voice 1.5, 6.5).
    var kind: InsulinKind?

    /// The units field on a value the first key replaces (records 2.4), or empty.
    static func units(_ prefilled: Int?) -> NumberEntry {
        NumberEntry(decimals: 0, maximum: HandEntry.units.upperBound, prefilled: prefilled)
    }
}

/// What the activity form holds.
struct ActivityFields: Equatable {
    /// Nil until the user chooses, where a dictated activity named none or several.
    var kind: ActivityKind?
    var minutes: NumberEntry
}

/// One form of the entry sheet, apart from its view: its fields, its time, whether it can be
/// saved, the save label and the write (records design, Entry sheet). `Fields` is what the form
/// holds; `HandEntry` decides whether it can be stored.
@Observable
final class EntryFormModel<Fields: Equatable> {
    var fields: Fields
    private(set) var time: EntryTime
    let editing: Record?
    /// The dictated record the form opened on.
    private(set) var spoken: SpokenEntryModel.Item?
    /// The identity a new event is stored with, known before it is written so that what is worked
    /// out for the form knows the event as this one from the moment it is stored.
    let newID = UUID()

    private var opening: Fields
    private var saved = false
    private let services: EntryServices
    private let makeDraft: (Fields, SpokenEntryModel.Item?, _ time: Date, _ now: Date) throws -> EntryDraft

    init(
        fields: Fields, configuration: EntryConfiguration, services: EntryServices,
        makeDraft: @escaping (Fields, SpokenEntryModel.Item?, _ time: Date, _ now: Date) throws -> EntryDraft
    ) {
        self.fields = fields
        opening = fields
        editing = configuration.editing
        spoken = configuration.spoken
        time = EntryTime(fixed: configuration.editing?.time ?? configuration.time, now: services.now())
        self.services = services
        self.makeDraft = makeDraft
    }

    /// What a save would write now; nil while a required value is missing or out of range.
    var draft: EntryDraft? {
        let now = services.now()
        return try? makeDraft(fields, spoken, time.saved(now: now), now)
    }

    /// The save control is disabled until `HandEntry` accepts the form's values (2.6).
    var canSave: Bool { draft != nil }

    var saveLabel: String { draft?.saveLabel ?? "Save" }

    /// True once a field differs from its opening state, until the record is saved (8.5). A dictated
    /// record is work as it opens.
    var holdsWork: Bool { !saved && (spoken != nil || fields != opening || time.touched) }

    func pick(_ date: Date) {
        time.pick(date)
    }

    /// Changes the opening state, for a form whose opening values are read after it appears.
    /// A form the user has already changed keeps what it holds.
    func open(with change: (inout Fields) -> Void) {
        let untouched = fields == opening
        change(&opening)
        if untouched {
            fields = opening
        }
    }

    /// Writes the record: a new one at the present moment read here unless a time was set (2.2),
    /// or the edit of the stored one (8.2).
    @discardableResult
    func save() async throws -> Record {
        let now = services.now()
        var draft = try makeDraft(fields, spoken, time.saved(now: now), now)
        if case .event(var event) = draft {
            event.id = newID
            draft = .event(event)
        }
        let written = try await services.write(draft, replacing: editing)
        didSave(written)
        return written
    }

    /// Writes what the form holds with `write`, for a new record that is more than one row; the time
    /// is as in `save`. The caller then says what was stored, with `didSave`.
    func save<Written>(_ write: @MainActor (Fields, _ time: Date) async throws -> Written) async throws -> Written {
        try await write(fields, time.saved(now: services.now()))
    }

    /// The record is stored, and noted where it was dictated.
    func didSave(_ record: Record) {
        saved = true
        if let spoken { services.afterSpokenSave(record, spoken) }
    }
}

extension EntryFormModel where Fields == CarbohydrateAmount {
    /// The carbohydrate-amount form: empty, or filled from the intake being edited.
    convenience init(configuration: EntryConfiguration, services: EntryServices) {
        var fields = CarbohydrateAmount()
        if case .event(let event) = configuration.editing {
            fields = CarbohydrateAmount(
                carbs: event.value.map { Int($0) }, protein: event.protein, fat: event.fat, alcohol: event.alcohol
            )
        } else if let item = configuration.spoken {
            fields = CarbohydrateAmount(item)
        }
        self.init(fields: fields, configuration: configuration, services: services) { fields, spoken, time, now in
            guard let carbs = fields.carbs.scaled else { throw EntryError.outOfRange }
            // A dictated food keeps its name, its words and its mark; the figures are the form's.
            var intake = spoken?.intake ?? SpokenIntake(carbs: carbs)
            (intake.carbs, intake.protein, intake.fat) = (carbs, fields.protein.scaled, fields.fat.scaled)
            (intake.alcohol, intake.time) = (fields.alcohol.value, time)
            guard case .event(let draft) = try Understood.intake(intake).draft(product: { _ in nil }, now: now) else {
                throw EntryError.outOfRange
            }
            return .event(draft)
        }
    }

    /// Takes the figures of another food or another amount. A field the user has typed in keeps what
    /// was typed (voice 6.3).
    func take(_ item: SpokenEntryModel.Item) {
        guard let spoken else { return }
        let (old, new) = (CarbohydrateAmount(spoken), CarbohydrateAmount(item))
        for field in [\CarbohydrateAmount.carbs, \.protein, \.fat, \.alcohol] where fields[keyPath: field] == old[keyPath: field] {
            fields[keyPath: field] = new[keyPath: field]
        }
        self.spoken = item
    }

    /// What the form's suggested dose is for: the amount and the time it shows. An edited intake
    /// keeps the offset stored on it; a new one has the device's (dosing 2.2). Its identity keeps
    /// the intake, once stored, from being counted as other food while the sheet closes.
    var subject: Subject {
        guard case .event(let event) = editing else {
            return Subject(id: newID, time: LocalInstant(time.picked, in: .current), grams: fields.carbs.scaled)
        }
        return Subject(
            id: event.id, time: LocalInstant(time.picked, utcOffsetMinutes: event.zoneOffset), grams: fields.carbs.scaled
        )
    }

    /// The preset this entry would make under `name`; throws where the name or the amounts are
    /// not a preset's (4.1).
    func preset(named name: String) throws -> Preset {
        guard let carbs = fields.carbs.scaled else { throw EntryError.outOfRange }
        return try Presets.validated(Preset(
            name: name, carbs: carbs, protein: fields.protein.scaled, fat: fields.fat.scaled, alcohol: fields.alcohol.value
        ))
    }

    /// `Save 62 g and add preset` (3.4).
    var presetActionLabel: String { "\(saveLabel) and add preset" }

    /// Saves the entry and then, once its write has committed, a preset made from it (3.4). A
    /// name that cannot be a preset's throws before anything is written, and a failed intake
    /// saves no preset.
    @discardableResult
    func saveAndAddPreset(named name: String, to presets: Presets) async throws -> Record {
        let preset = try preset(named: name)
        let written = try await save()
        try presets.save(preset)
        return written
    }
}

extension EntryFormModel where Fields == InsulinFields {
    /// The insulin form: filled from the dose being edited, or empty until `InsulinFormModel` has
    /// read what it opens with.
    convenience init(configuration: EntryConfiguration, services: EntryServices) {
        var units: Int?
        var kind: InsulinKind? = .bolus
        if case .event(let event) = configuration.editing {
            units = event.value.map { Int($0) }
            kind = event.kind.flatMap(InsulinKind.init(rawValue:)) ?? .bolus
        } else if case .dose(let said, let saidKind, _) = configuration.spoken?.request {
            (units, kind) = (said, saidKind)
        }
        let fields = InsulinFields(units: InsulinFields.units(units), kind: kind)
        let product = services.product
        self.init(fields: fields, configuration: configuration, services: services) { fields, _, time, now in
            guard let units = fields.units.scaled, let kind = fields.kind else { throw EntryError.outOfRange }
            return .event(try HandEntry.insulin(
                units: units, kind: kind, product: product(kind), time: time, now: now
            ))
        }
    }
}

extension EntryFormModel where Fields == NumberEntry {
    /// The glucose form: empty, or filled from the reading being edited.
    convenience init(configuration: EntryConfiguration, services: EntryServices) {
        var tenths: Int?
        if case .reading(let reading) = configuration.editing {
            tenths = Int((reading.value * 10).rounded())
        } else if case .complete(.glucose(let value, _)) = configuration.spoken?.resolution {
            tenths = Int((value * 10).rounded())
        }
        let fields = NumberEntry(decimals: 1, maximum: HandEntry.glucoseTenths.upperBound, prefilled: tenths)
        self.init(fields: fields, configuration: configuration, services: services) { fields, _, time, now in
            guard let value = fields.value else { throw EntryError.outOfRange }
            return .reading(try HandEntry.glucose(value: value, time: time, now: now))
        }
    }
}

extension EntryFormModel where Fields == ActivityFields {
    /// The activity form: filled from the activity being edited, or on `walk` until
    /// `openOnLastKind` has read the last kind.
    convenience init(configuration: EntryConfiguration, services: EntryServices) {
        var kind: ActivityKind? = .walk
        var minutes: Int?
        if case .event(let event) = configuration.editing {
            kind = event.kind.flatMap(ActivityKind.init(rawValue:)) ?? .other
            minutes = event.value.map { Int($0) }
        } else if case .activity(let said, let saidMinutes, _) = configuration.spoken?.request {
            (kind, minutes) = (said, saidMinutes)
        }
        let fields = ActivityFields(kind: kind, minutes: NumberEntry(decimals: 0, maximum: HandEntry.minutes.upperBound, prefilled: minutes))
        self.init(fields: fields, configuration: configuration, services: services) { fields, _, time, now in
            guard let kind = fields.kind else { throw EntryError.outOfRange }
            return .event(try HandEntry.activity(kind: kind, minutes: fields.minutes.scaled, time: time, now: now))
        }
    }

    /// A new activity opens with the kind of the last one selected (7.2).
    func openOnLastKind(from services: EntryServices) async {
        guard editing == nil, spoken == nil, let kind = try? await services.lastActivityKind() else { return }
        open { $0.kind = kind }
    }
}

extension CarbohydrateAmount {
    /// The figures a dictated food was found to have; empty while there are none.
    init(_ item: SpokenEntryModel.Item) {
        guard case .complete(.intake(let intake)) = item.resolution else {
            self.init()
            return
        }
        self.init(carbs: intake.carbs, protein: intake.protein, fat: intake.fat, alcohol: intake.alcohol)
    }
}
