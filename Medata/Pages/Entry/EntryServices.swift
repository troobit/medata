import Dosing
import Foundation
import GRDB
import Navigation
import Platform
import Records

/// What a form of the entry sheet is about to write.
nonisolated enum EntryDraft: Sendable {
    case event(EventDraft)
    case reading(ReadingDraft)

    var saveLabel: String {
        switch self {
        case .event(let draft): EventText.saveLabel(draft)
        case .reading(let draft): EventText.saveLabel(draft)
        }
    }
}

/// What the entry sheet writes through and reads from. The app makes one and hands it to every
/// presentation of the sheet.
struct EntryServices {
    let database: any DatabaseWriter
    let log: EventLog
    let presets: Presets
    /// Reads what a suggested dose is worked out from.
    let dose: DoseContextLoader
    /// The scheduled doses, one of which a new insulin dose can log.
    let schedules: ScheduledDoseStore
    /// The present moment, read inside each save (2.2).
    var now: @Sendable () -> Date = { .now }
    /// The product name set for a kind in the insulin settings, for a dose whose kind is edited (8.4).
    var product: (InsulinKind) -> String? = { _ in nil }
    /// Given each new carbohydrate intake once it is written (3.3, 3.4, 4.3). The shell supplies it.
    var afterCarbohydrateSave: (Event) async -> Void = { _ in }
    /// Given the question a saved insulin dose leaves (dosing 11.10). The shell supplies it.
    var ask: (ScheduleQuestion) -> Void = { _ in }
    /// Makes what the sheet's microphone works through (voice 6.1). Nil where the sheet has none.
    var spoken: (() -> SpokenEntryModel)?
    /// Given each record saved from dictation, with the sentence it came from (voice 5.2, 7.2). The shell supplies it.
    var afterSpokenSave: (Record, Heard) -> Void = { _, _ in }

    private let errors = Log(category: "dosing")

    /// Writes the draft as a new record, or onto the stored record it edits, in one transaction.
    func write(_ draft: EntryDraft, replacing stored: Record?) async throws -> Record {
        let log = log
        return try await database.write { db in
            switch (draft, stored) {
            case (.event(let draft), nil):
                return .event(try log.insert(draft, in: db))
            case (.event(let draft), .event(let event)):
                let edited = HandEntry.edit(event, to: draft)
                try log.update(edited, in: db)
                return .event(edited)
            case (.reading(let draft), nil):
                guard let reading = try log.insert([draft], in: db).first else { throw EntryError.outOfRange }
                return .reading(reading)
            case (.reading(let draft), .reading(let reading)):
                let edited = HandEntry.edit(reading, to: draft)
                try log.update(edited, in: db)
                return .reading(edited)
            default:
                throw EntryError.outOfRange
            }
        }
    }

    /// The dose a save through `InsulinDoseSaver` stored, which returns no identity: the newest insulin event of
    /// that instant, units and kind (voice Q41). Nil where there is none.
    func stored(_ dose: NewInsulinDose) async throws -> Event? {
        let log = log
        return try await database.read { db in
            try log.events(in: [RecordStream(rawValue: EventType.insulin.rawValue)], from: dose.time, to: dose.time + 0.001, in: db)
                .last { $0.value == Double(dose.units) && $0.kind == dose.kind.rawValue }
        }
    }

    /// The stored record a reference names. Nil where it is no longer stored.
    func stored(_ ref: RecordRef) async throws -> Record? {
        let log = log
        return try await database.read { db in
            switch ref {
            case .event(let id): try log.event(id, in: db).map { .event($0) }
            case .reading(let seq): try log.reading(seq, in: db).map { .reading($0) }
            }
        }
    }

    /// The suggested dose of the amount form (dosing 6.1): worked out for the present on a new
    /// entry, and for the record's own time on an edit.
    func suggestedDose(editing record: Record?) -> SuggestedDoseModel {
        let reference: SuggestedDoseModel.Reference = if case .event(let event) = record { .at(LocalInstant(of: event)) } else { .present }
        return SuggestedDoseModel(database: database, loader: dose, reference: reference, now: now)
    }

    /// The correction's suggested dose, for the insulin form (dosing 6.1).
    func correction() -> SuggestedDoseModel {
        SuggestedDoseModel(database: database, loader: dose, reference: .present, now: now)
    }

    /// What a new insulin dose can open with, as of now (dosing 8.2). Nil where the read failed.
    func insulinContext(for prefill: InsulinPrefill?) async -> InsulinSheetContext? {
        let (dose, schedules, present) = (dose, schedules, LocalInstant(now(), in: .current))
        return await read { try loadInsulinSheetContext($0, loader: dose, schedules: schedules, prefill: prefill, now: present) }
    }

    /// Opens the insulin mode for a meal or intake just stored, where it is recent and suggests a dose
    /// (dosing 8.6). The surface it was entered on holds no work by then, so the router closes that first.
    func offerBolus(for meal: UUID, through router: AppRouter) async {
        let (dose, present) = (dose, LocalInstant(now(), in: .current))
        if await read({ try shouldOfferBolus($0, loader: dose, subject: meal, now: present) }) == true {
            router.open(.entry(.insulin))
        }
    }

    /// `Yes` to a question. Where the write fails nothing is written, and the scheduled dose comes due
    /// as usual (dosing 11.10).
    func confirm(_ question: ScheduleQuestion) {
        do {
            try schedules.confirm(question)
        } catch {
            errors.error(DosingLog.failed(.scheduleConfirm, error))
        }
    }

    private func read<Value: Sendable>(_ value: @Sendable @escaping (Database) throws -> Value) async -> Value? {
        do {
            return try await database.read(value)
        } catch is CancellationError {
            return nil
        } catch {
            errors.error(DosingLog.failed(.doseRead, error))
            return nil
        }
    }

    /// The kind the activity form opens with (7.2).
    func lastActivityKind() async throws -> ActivityKind {
        let log = log
        return try await database.read { try log.lastManualActivityKind(in: $0) }
    }
}
