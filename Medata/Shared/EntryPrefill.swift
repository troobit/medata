import Dosing
import Foundation
import Observation

/// What an in-app open of the entry sheet carries (dosing design, Insulin sheet). A caller sets
/// it and then calls `router.open`; the Entry page takes it as it appears and clears it.
@Observable
final class EntryPrefill {
    /// The time the sheet opens with (15.3).
    var time: Date?
    /// What the insulin mode opens for (7.12, 11.6).
    var insulin: InsulinPrefill?

    /// What the Entry page took from the holder as it appeared.
    struct Taken: Equatable {
        var time: Date?
        var insulin: InsulinPrefill?
    }

    /// Hands over what the holder carries and clears it, so one open is taken once.
    func take() -> Taken {
        let taken = Taken(time: time, insulin: insulin)
        time = nil
        insulin = nil
        return taken
    }
}
