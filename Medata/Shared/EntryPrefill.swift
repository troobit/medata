import Dosing
import Foundation
import Navigation

/// What an in-app open of the entry sheet carries (dosing 7.12, 11.6, 15.3). The app makes one. A
/// caller sets it and then opens the sheet; the Entry page takes it and clears it.
@Observable
final class EntryPrefill {
    /// The time a carbohydrate entry opens with, from the line for a low.
    var time: Date?
    var insulin: InsulinPrefill?

    /// Opens the insulin mode carrying `insulin`.
    func open(_ insulin: InsulinPrefill, through router: AppRouter) {
        self.insulin = insulin
        router.open(.entry(.insulin))
    }
}
