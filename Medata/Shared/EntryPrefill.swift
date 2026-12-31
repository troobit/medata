import Dosing
import Foundation
import Navigation
import Records

/// What an in-app open of the entry sheet carries (dosing 7.12, 11.6, 15.3). The app makes one. A
/// caller sets it and then opens the sheet; the shell takes it for the form that shows.
@Observable
final class EntryPrefill {
    /// The time a carbohydrate entry opens with, from the line for a low.
    var time: Date?
    var insulin: InsulinPrefill?
    /// The stored record the Records page is to open its editor on, from `Adjust` on a spoken record's card (voice 5.1).
    var edit: RecordRef?

    /// Opens the insulin mode carrying `insulin`.
    func open(_ insulin: InsulinPrefill, through router: AppRouter) {
        self.insulin = insulin
        router.open(.entry(.insulin))
    }

    /// Opens the carbohydrate mode, on its preset list, with its time set to `time`.
    func openCarbohydrate(at time: Date, through router: AppRouter) {
        self.time = time
        router.open(.entry(.intake))
    }

    /// Selects Records, whose page opens its editor on `record` once nothing is presented over it.
    func openEditor(of record: RecordRef, through router: AppRouter) {
        edit = record
        router.select(.records)
    }

    /// Takes the record to edit, leaving none for the next time.
    func takeEdit() -> RecordRef? {
        defer { edit = nil }
        return edit
    }

    /// What was set, as one opening of the sheet has it.
    struct Carried: Equatable {
        var time: Date?
        var insulin: InsulinPrefill?
    }

    /// Takes what was set, leaving nothing for the next opening. Nil where nothing was.
    func take() -> Carried? {
        let carried = Carried(time: time, insulin: insulin)
        (time, insulin) = (nil, nil)
        return carried == Carried() ? nil : carried
    }
}
