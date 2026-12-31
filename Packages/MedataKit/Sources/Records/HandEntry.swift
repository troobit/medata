import Foundation
import GRDB

public enum EntryError: Error, Equatable {
    /// A value outside its range, or a time later than the present moment.
    case outOfRange
}

public enum InsulinKind: String, CaseIterable, Codable, Sendable {
    case bolus, basal
}

/// The kinds of activity, stored as these strings (records 7.1).
public enum ActivityKind: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case swim, waterPolo = "water polo", cycle, run, walk, gym, other
}

/// Builds what each mode of the entry sheet writes, and is the one place ranges are checked
/// (records design, Hand entry). Every function throws `EntryError.outOfRange` for a value outside
/// its range or a time later than `now`, so no caller can store one (2.2, 8.3).
public enum HandEntry {
    /// The mark of a record the user typed.
    public static let manual = "manual"
    /// The mark of an intake written by a tap on a preset.
    public static let quickAdd = "quick add"

    // The ranges, each written once. The entry forms take their upper bounds as the field's
    // maximum, so a field cannot accept what the save refuses. A one-decimal value is in tenths,
    // as `NumberEntry` holds it.

    /// Carbohydrate in whole grams; from 0 where protein or fat above 0 g, or alcohol, is given (3.2).
    public static let carbs = 1...999
    /// Protein and fat in whole grams (3.2).
    public static let macro = 0...999
    /// Standard drinks in tenths: 1 is 0.1 and 300 is 30.0 (3.2).
    public static let alcoholTenths = 1...300
    /// Whole units (5.1).
    public static let units = 1...60
    /// mmol/L in tenths: 10 is 1.0 and 300 is 30.0 (6.1).
    public static let glucoseTenths = 10...300
    /// Whole minutes (7.1).
    public static let minutes = 1...999

    /// Carbohydrate, protein and fat in whole grams and alcohol in standard drinks, each in its
    /// range above. A field left nil is no key in `detail`.
    public static func intake(
        carbs: Int, protein: Int? = nil, fat: Int? = nil, alcohol: Double? = nil, mark: String = manual, time: Date,
        now: Date = .now
    ) throws -> EventDraft {
        // 0 g is an intake where it holds protein, fat or alcohol (3.2).
        let holdsOther = (protein ?? 0) > 0 || (fat ?? 0) > 0 || alcohol != nil
        try check((holdsOther ? 0 : Self.carbs.lowerBound)...Self.carbs.upperBound ~= carbs, time, now)
        try check(protein.map { macro ~= $0 } ?? true, time, now)
        try check(fat.map { macro ~= $0 } ?? true, time, now)
        try check(alcohol.map { inTenths(alcoholTenths) ~= $0 } ?? true, time, now)

        var detail = Detail()
        detail[Key.protein] = protein.map { .number(Double($0)) }
        detail[Key.fat] = fat.map { .number(Double($0)) }
        detail[Key.alcohol] = alcohol.map { .number($0) }
        return EventDraft(type: .intake, time: time, value: Double(carbs), mark: mark, detail: detail)
    }

    /// Whole units (5.1). `product` is the name set for the kind in the insulin settings; nil
    /// where none is set.
    public static func insulin(
        units: Int, kind: InsulinKind, product: String?, time: Date, now: Date = .now
    ) throws -> EventDraft {
        try check(Self.units ~= units, time, now)
        var detail = Detail()
        detail[Key.product] = product.map { .string($0) }
        return EventDraft(
            type: .insulin, time: time, value: Double(units), kind: kind.rawValue, mark: manual, detail: detail
        )
    }

    /// mmol/L (6.1), as a `bgl` reading marked `manual` (6.2).
    public static func glucose(value: Double, time: Date, now: Date = .now) throws -> ReadingDraft {
        try check(inTenths(glucoseTenths) ~= value, time, now)
        return ReadingDraft(time: time, value: value, kind: "bgl", mark: manual)
    }

    /// A kind and, where recorded, whole minutes (7.1). `time` is when it ended (7.4).
    public static func activity(kind: ActivityKind, minutes: Int?, time: Date, now: Date = .now) throws -> EventDraft {
        try check(minutes.map { Self.minutes ~= $0 } ?? true, time, now)
        return EventDraft(
            type: .activity, time: time, value: minutes.map(Double.init), kind: kind.rawValue, mark: manual
        )
    }

    // MARK: Editing

    /// The stored event with a draft's values in place of its own, for `EventLog.update` (8.2).
    /// The draft's own `detail` keys replace the stored ones and every other key is kept. An
    /// insulin dose keeps its product name unless its kind changes (8.4).
    public static func edit(_ event: Event, to draft: EventDraft) -> Event {
        var edited = event
        edited.time = draft.time
        edited.value = draft.value
        edited.kind = draft.kind
        switch event.type {
        case .intake:
            for key in [Key.protein, Key.fat, Key.alcohol] {
                edited.detail[key] = draft.detail[key]
            }
        case .insulin where draft.kind != event.kind:
            edited.detail[Key.product] = draft.detail[Key.product]
        default:
            break
        }
        return edited
    }

    /// The stored reading with a draft's time and value, for `EventLog.update`.
    public static func edit(_ reading: Reading, to draft: ReadingDraft) -> Reading {
        var edited = reading
        edited.time = draft.time
        edited.value = draft.value
        return edited
    }

    // MARK: Private

    enum Key {
        static let protein = "protein_g"
        static let fat = "fat_g"
        static let alcohol = "alcohol_std"
        static let product = "product"
    }

    private static func check(_ inRange: Bool, _ time: Date, _ now: Date) throws {
        guard inRange, time <= now else { throw EntryError.outOfRange }
    }

    /// A range in tenths as the values it holds: `1...300` is 0.1–30.0.
    private static func inTenths(_ range: ClosedRange<Int>) -> ClosedRange<Double> {
        Double(range.lowerBound) / 10...Double(range.upperBound) / 10
    }
}

// MARK: - What hand entry wrote, read back

extension Event {
    /// Whether the entry sheet can change this record (8.1): every intake and insulin dose, and
    /// an activity marked `manual`.
    public var isEditable: Bool {
        switch type {
        case .intake, .insulin: true
        case .activity: mark == HandEntry.manual
        default: false
        }
    }

    /// An intake's protein in grams; nil where none was entered.
    public var protein: Int? { number(HandEntry.Key.protein).map { Int($0) } }
    /// An intake's fat in grams; nil where none was entered.
    public var fat: Int? { number(HandEntry.Key.fat).map { Int($0) } }
    /// An intake's alcohol in standard drinks; nil where none was entered.
    public var alcohol: Double? { number(HandEntry.Key.alcohol) }

    /// An insulin dose's product name; nil where none was set.
    public var product: String? {
        if case .string(let name) = detail[HandEntry.Key.product] { name } else { nil }
    }

    /// An intake's name: the food matched, a quick add's name, or the name given with a stated figure.
    /// Nil where it has none.
    public var food: String? {
        if case .string(let name) = detail[IntakeKey.food] { name } else { nil }
    }

    private func number(_ key: String) -> Double? {
        if case .number(let number) = detail[key] { number } else { nil }
    }
}

/// The keys an intake's `detail` holds beside hand entry's own, written where the intake was spoken
/// (voice design, Data Models). `HandEntry.edit` keeps them.
public enum IntakeKey {
    /// The intake's name.
    public static let food = "food"
    /// The words of the food, as received.
    public static let spoken = "spoken"
}

extension Reading {
    /// Whether the entry sheet can change this reading (8.1): one marked `manual`.
    public var isEditable: Bool { mark == HandEntry.manual }
}

extension EventLog {
    /// The kind of the stored `manual` activity with the latest time, or `walk` when there is
    /// none (7.2).
    public func lastManualActivityKind(in db: Database) throws -> ActivityKind {
        let kind = try String.fetchOne(
            db,
            sql: "SELECT kind FROM event WHERE type = 'activity' AND mark = ? ORDER BY time DESC, seq DESC LIMIT 1",
            arguments: [HandEntry.manual]
        )
        return kind.flatMap(ActivityKind.init(rawValue:)) ?? .walk
    }

    /// The stored insulin dose of `kind` with the latest time.
    public func latestDose(of kind: InsulinKind, in db: Database) throws -> Event? {
        try Row.fetchOne(
            db,
            sql: "SELECT * FROM event WHERE type = 'insulin' AND kind = ? ORDER BY time DESC, seq DESC LIMIT 1",
            arguments: [kind.rawValue]
        ).map(Event.init(row:))
    }
}
