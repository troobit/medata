import Foundation
import GRDB

/// A value outside its range, or a time later than the present moment (2.2, 8.3).
public enum EntryError: Error, Equatable {
    case outOfRange
}

/// The kinds of activity, stored as these strings (7.1).
public enum ActivityKind: String, CaseIterable, Sendable {
    case swim
    case waterPolo = "water polo"
    case cycle, run, walk, gym, other
}

/// Builds the draft each hand-entry mode writes, and is the one place their ranges are checked
/// (records design, Hand entry). Every function throws `EntryError.outOfRange` for a value outside
/// its range or a `time` later than `now`, so no caller can store one. An optional value left
/// empty is nil and stored as absent; an entered `0` is stored as zero (3.2, 7.3).
public enum HandEntry {
    public static let manual = "manual"
    public static let quickAdd = "quick add"
    public static let insulinKinds = ["bolus", "basal"]

    /// Grams; from 0 where alcohol is given (3.2).
    public static let carbohydrate = 1 ... 999
    /// Protein and fat, grams (3.2).
    public static let macro = 0 ... 999
    /// Standard drinks in tenths, so 1 is 0.1 and 300 is 30.0 (3.2).
    public static let alcoholTenths = 1 ... 300
    public static let units = 1 ... 60
    /// mmol/L in tenths, so 10 is 1.0 and 300 is 30.0 (6.1).
    public static let glucoseTenths = 10 ... 300
    public static let minutes = 1 ... 999

    /// An intake: `value` is the carbohydrate in grams, and `detail` holds `protein_g`, `fat_g` and
    /// `alcohol_std` where they are given (3.2, 3.3, 4.3).
    public static func intake(
        carbs: Int, protein: Int?, fat: Int?, alcohol: Double?, mark: String, time: Date, now: Date = .now
    ) throws -> EventDraft {
        let alcohol = try checkIntake(carbs: carbs, protein: protein, fat: fat, alcohol: alcohol)
        try check(time, now: now)
        var detail: Detail = [:]
        detail["protein_g"] = protein.map { .number(Double($0)) }
        detail["fat_g"] = fat.map { .number(Double($0)) }
        detail["alcohol_std"] = alcohol.map { .number($0) }
        return EventDraft(type: .intake, time: time, value: Double(carbs), mark: mark, detail: detail)
    }

    /// An insulin dose: `value` is the units, `kind` is `bolus` or `basal`, and `detail` holds the
    /// product name set for that kind, where one is given (5.1, 5.2).
    public static func insulin(units: Int, kind: String, product: String?, time: Date, now: Date = .now) throws -> EventDraft {
        guard Self.units.contains(units), insulinKinds.contains(kind) else { throw EntryError.outOfRange }
        try check(time, now: now)
        var detail: Detail = [:]
        detail["product"] = product.map { .string($0) }
        return EventDraft(type: .insulin, time: time, value: Double(units), kind: kind, mark: manual, detail: detail)
    }

    /// A meter reading: a `bgl` reading marked `manual` (6.1, 6.2).
    public static func glucose(value: Double, time: Date, now: Date = .now) throws -> ReadingDraft {
        let value = try inTenths(value, glucoseTenths)
        try check(time, now: now)
        return ReadingDraft(time: time, value: value, kind: "bgl", mark: manual)
    }

    /// An activity ending at `time`: `value` is the minutes, or nil where none are given (7.1, 7.3, 7.4).
    public static func activity(kind: ActivityKind, minutes: Int?, time: Date, now: Date = .now) throws -> EventDraft {
        if let minutes, !Self.minutes.contains(minutes) { throw EntryError.outOfRange }
        try check(time, now: now)
        return EventDraft(type: .activity, time: time, value: minutes.map(Double.init), kind: kind.rawValue, mark: manual)
    }

    /// `event` with the time, value and kind of `draft`, a draft of the same type built by the
    /// function above. Only the `detail` keys the entry sheet writes are replaced, so keys another
    /// module wrote stay. An insulin dose keeps its product unless its kind changes (8.2, 8.4).
    public static func edit(_ event: Event, to draft: EventDraft) -> Event {
        precondition(draft.type == event.type, "an edit keeps the event's type")
        var edited = event
        edited.time = draft.time
        edited.value = draft.value
        edited.kind = draft.kind
        switch event.type {
        case .intake:
            for key in ["protein_g", "fat_g", "alcohol_std"] {
                edited.detail[key] = draft.detail[key]
            }
        case .insulin where draft.kind != event.kind:
            edited.detail["product"] = draft.detail["product"]
        default:
            break
        }
        return edited
    }

    /// `reading` with the time and value of `draft` (8.2).
    public static func edit(_ reading: Reading, to draft: ReadingDraft) -> Reading {
        var edited = reading
        edited.time = draft.time
        edited.value = draft.value
        return edited
    }

    /// The carbohydrate row of the design's table, which presets share (4.1). Gives the alcohol to
    /// one decimal place.
    @discardableResult
    static func checkIntake(carbs: Int, protein: Int?, fat: Int?, alcohol: Double?) throws -> Double? {
        let lowest = alcohol == nil ? carbohydrate.lowerBound : 0
        guard (lowest ... carbohydrate.upperBound).contains(carbs) else { throw EntryError.outOfRange }
        for grams in [protein, fat].compactMap(\.self) where !macro.contains(grams) {
            throw EntryError.outOfRange
        }
        return try alcohol.map { try inTenths($0, alcoholTenths) }
    }

    /// A record is of something that happened, so its time cannot be later than now (2.2).
    private static func check(_ time: Date, now: Date) throws {
        guard time <= now else { throw EntryError.outOfRange }
    }

    /// `value`, a number to one decimal place whose count of tenths is in `range`, as the `Double`
    /// nearest that count. `2.25` has a finer fraction and is refused.
    private static func inTenths(_ value: Double, _ range: ClosedRange<Int>) throws -> Double {
        let scaled = (value * 10).rounded()
        guard abs(value * 10 - scaled) < 1e-6, Double(range.lowerBound) <= scaled, scaled <= Double(range.upperBound) else {
            throw EntryError.outOfRange
        }
        return scaled / 10
    }
}

extension Event {
    /// Every intake and insulin dose, and an activity marked `manual`, can be opened and changed (8.1).
    public var isEditable: Bool {
        switch type {
        case .intake, .insulin: true
        case .activity: mark == HandEntry.manual
        default: false
        }
    }
}

extension Reading {
    /// A reading typed by hand can be opened and changed (8.1).
    public var isEditable: Bool {
        mark == HandEntry.manual
    }
}

extension EventLog {
    /// The kind of the stored `manual` activity with the latest time, or walk when there is none (7.2).
    public func lastManualActivityKind(in db: Database) throws -> ActivityKind {
        let kind = try String.fetchOne(db, sql: """
            SELECT kind FROM event
            WHERE type = ? AND mark = ?
            ORDER BY time DESC, seq DESC LIMIT 1
            """, arguments: [EventType.activity.rawValue, HandEntry.manual])
        return kind.flatMap(ActivityKind.init(rawValue:)) ?? .walk
    }
}
