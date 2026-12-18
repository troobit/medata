import Foundation
import GRDB
import Navigation
import Records
import SwiftUI

/// What the entry sheet opens on (records design, Entry sheet).
struct EntryConfiguration {
    /// A stored record opened from Records to be changed (8.1).
    enum Record {
        case event(Event)
        case reading(Reading)
    }

    var mode: EntryMode
    /// A time set by the opener (4.3). Nil until dosing sets one through its `EntryPrefill`.
    var time: Date?
    var editing: Record?

    init(mode: EntryMode, time: Date? = nil) {
        self.mode = mode
        self.time = time
    }

    /// The editor of 8.1: the record's own form, filled with its values and time.
    init(editing record: Record) {
        switch record {
        case .reading: mode = .glucose
        case .event(let event) where event.type == .insulin: mode = .insulin
        case .event(let event) where event.type == .activity: mode = .activity
        case .event: mode = .carbohydrate
        }
        editing = record
    }

    var editedEvent: Event? {
        if case .event(let event) = editing { event } else { nil }
    }

    var editedReading: Reading? {
        if case .reading(let reading) = editing { reading } else { nil }
    }
}

/// What the entry sheet needs from the app shell. `Records` calls no other module, so the values
/// another module owns arrive here as closures (records design, Data flow).
struct EntryContext {
    let log: EventLog
    let presets: Presets
    /// The product name the insulin settings give for a kind (5.2). Nil until dosing supplies it.
    var product: (String) -> String? = { _ in nil }
    /// Receives each new carbohydrate record from the preset list and the amount form, after its
    /// write, for dosing to decide whether the insulin sheet opens (3.3, 4.3). Does nothing until
    /// dosing fills it.
    var carbohydrateSaved: (Event) -> Void = { _ in }
    /// The present moment, read when a form opens and again inside each save (2.2).
    var now: () -> Date = { .now }

    /// One write transaction on the event log's database (1.5).
    func write<T: Sendable>(_ updates: @escaping @Sendable (Database) throws -> T) async throws -> T {
        try await log.storage.database.write(updates)
    }
}

/// The time of a form's record (2.2, 8.2). Until the user sets it, a new record is stored at the
/// instant of saving, or at the time the opener set; an edited record keeps its stored time.
struct EntryTime: Equatable {
    /// What the picker shows.
    private(set) var shown: Date
    private(set) var touched = false
    /// The time a save uses until the user sets one: the edited record's or the opener's.
    private let fixed: Date?

    init(fixed: Date?, now: Date) {
        self.fixed = fixed
        shown = fixed ?? now
    }

    mutating func set(_ time: Date) {
        shown = time
        touched = true
    }

    func saved(now: Date) -> Date {
        touched ? shown : fixed ?? now
    }
}

/// The time row of every form: a compact picker that cannot go later than now (2.2).
struct EntryTimeRow: View {
    @Binding var time: EntryTime

    var body: some View {
        DatePicker("Time", selection: Binding(get: { time.shown }, set: { time.set($0) }), in: ...Date.now)
            .datePickerStyle(.compact)
            .accessibilityIdentifier("EntryTime")
    }
}
