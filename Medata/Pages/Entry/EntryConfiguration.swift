import Dosing
import Foundation
import Navigation
import Records

/// A stored record of either table, as the entry sheet edits one (records 8.1).
nonisolated enum Record: Equatable, Sendable {
    case event(Event)
    case reading(Reading)

    var time: Date {
        switch self {
        case .event(let event): event.time
        case .reading(let reading): reading.time
        }
    }
}

/// What the entry sheet opens with (records design, Entry sheet).
struct EntryConfiguration {
    var mode: EntryMode
    /// A time set by the opener (4.3). A new record is stored at it unless the user sets another.
    var time: Date?
    /// What a new insulin dose is opened for (dosing 7.12, 11.6).
    var insulin: InsulinPrefill?
    /// The record to change (8.1). The page then shows that record's form and nothing else.
    var editing: Record?

    init(mode: EntryMode, time: Date? = nil) {
        self.mode = mode
        self.time = time
    }

    /// The sheet as the shell opens it in a mode, with what an in-app open carried. Each part is for
    /// one mode and reaches no other from the mode menu: a time is for carbohydrate, and an insulin
    /// prefill, whose meal gives the dose its time, is for insulin.
    init(mode: EntryMode, carrying carried: EntryPrefill.Carried) {
        self.mode = mode
        switch mode {
        case .intake, .carbohydrate:
            time = carried.time
        case .insulin:
            insulin = carried.insulin
            if case .unbolused(_, let mealTime) = carried.insulin { time = mealTime }
        case .glucose, .activity:
            break
        }
    }

    /// The editor of a stored record, on the form of its type. Nil for a record with no form.
    init?(editing record: Record) {
        switch record {
        case .event(let event) where event.type == .intake: mode = .carbohydrate
        case .event(let event) where event.type == .insulin: mode = .insulin
        case .event(let event) where event.type == .activity: mode = .activity
        case .reading: mode = .glucose
        case .event: return nil
        }
        editing = record
    }

    /// The editor has no mode menu, preset list or preset action (8.1).
    var isEditing: Bool { editing != nil }
    var showsModeMenu: Bool { !isEditing }
    var showsPresetList: Bool { !isEditing && mode == .intake }
    var showsPresetAction: Bool { !isEditing && mode == .carbohydrate }
}
