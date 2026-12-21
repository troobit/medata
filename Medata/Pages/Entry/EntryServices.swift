import Dosing
import Foundation
import GRDB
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
    /// The present moment, read inside each save (2.2).
    var now: () -> Date = { .now }
    /// The product name set for a kind in the insulin settings (5.2). Dosing supplies it.
    var product: (InsulinKind) -> String? = { _ in nil }
    /// Given each new carbohydrate intake once it is written (3.3, 3.4, 4.3). Dosing supplies it.
    var afterCarbohydrateSave: (Event) -> Void = { _ in }
    /// Makes the model behind a dose pill for a reference instant (dosing 6.1). Dosing supplies it;
    /// with none no pill is drawn.
    var suggestedDose: ((SuggestedDoseModel.Reference) -> SuggestedDoseModel)?
    /// Reads what a new insulin dose opens with, once, as the insulin form appears (dosing
    /// section 8). Dosing supplies it; with none the form opens empty.
    var insulinSheet: ((InsulinPrefill?) async throws -> InsulinSheetContext)?
    /// Writes a new insulin dose with its snapshot and its link to a scheduled dose (dosing 9.1,
    /// 11.6, 11.9, 11.10). Dosing supplies it; with none the dose is written as any other record.
    var saveInsulin: ((NewInsulinDose, Opening?, Occurrence?) async throws -> Void)?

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

    /// The kind the activity form opens with (7.2).
    func lastActivityKind() async throws -> ActivityKind {
        let log = log
        return try await database.read { try log.lastManualActivityKind(in: $0) }
    }
}
