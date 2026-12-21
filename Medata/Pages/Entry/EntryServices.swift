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
    /// Reads what a suggested dose is worked out from.
    let dose: DoseContextLoader
    /// The present moment, read inside each save (2.2).
    var now: () -> Date = { .now }
    /// The product name set for a kind in the insulin settings (5.2). Dosing supplies it.
    var product: (InsulinKind) -> String? = { _ in nil }
    /// Given each new carbohydrate intake once it is written (3.3, 3.4, 4.3). Dosing supplies it.
    var afterCarbohydrateSave: (Event) -> Void = { _ in }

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

    /// The suggested dose of the amount form (dosing 6.1): worked out for the present on a new
    /// entry, and for the record's own time on an edit.
    func suggestedDose(editing record: Record?) -> SuggestedDoseModel {
        let reference: SuggestedDoseModel.Reference = if case .event(let event) = record { .at(LocalInstant(of: event)) } else { .present }
        return SuggestedDoseModel(database: database, loader: dose, reference: reference)
    }

    /// The kind the activity form opens with (7.2).
    func lastActivityKind() async throws -> ActivityKind {
        let log = log
        return try await database.read { try log.lastManualActivityKind(in: $0) }
    }
}
