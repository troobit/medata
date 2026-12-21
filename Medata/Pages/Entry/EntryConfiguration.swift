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
    /// The record to change (8.1). The page then shows that record's form and nothing else.
    var editing: Record?
    /// What the insulin mode was opened for: a scheduled dose's occurrence or a `no bolus
    /// recorded` line (dosing 7.12, 11.6).
    var insulin: InsulinPrefill?

    init(mode: EntryMode, time: Date? = nil) {
        self.mode = mode
        self.time = time
    }

    /// The sheet as an in-app open asked for it (dosing design, Insulin sheet). The insulin mode
    /// opened from a `no bolus recorded` line holds that meal's or intake's time (7.12).
    init(mode: EntryMode, taking prefill: EntryPrefill.Taken) {
        self.mode = mode
        time = prefill.time
        guard mode == .insulin else { return }
        insulin = prefill.insulin
        if time == nil, case .unbolused(_, let subjectTime) = prefill.insulin {
            time = subjectTime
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
