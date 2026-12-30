import FoodLookup
import Foundation
import Records

/// What was said, from Siri or from dictation, with what was not said left nil. A time is the words
/// received, so that one parser reads it for both.
public enum SpokenRequest: Equatable, Sendable {
    case dose(units: Int?, kind: InsulinKind?, time: String?)
    /// `phrase` is the food with any amount, in the user's words: `two muffins`.
    case food(phrase: String, place: String?, time: String?)
    case carbohydrate(grams: Int?, name: String?, time: String?)
    case glucose(value: Double?, time: String?)
    case activity(kind: ActivityKind?, minutes: Int?, time: String?)

    /// Its name in `Requests.json`.
    public var name: String {
        switch self {
        case .dose: "dose"
        case .food: "food"
        case .carbohydrate: "carbohydrate"
        case .glucose: "glucose"
        case .activity: "activity"
        }
    }
}

/// The one value a request still needs. Siri asks for it alone; the sheet leaves its field empty.
public enum Missing: Equatable, Sendable {
    case units, kind, glucose, activityKind
    /// Not understood, or later than now (4.3).
    case time(said: String)
    /// Several foods that differ, the best first (lookup 2.4).
    case whichFood([FoodMatch])
    /// No usual serving, or a volume, and no weight said (lookup 2.3).
    case amount(of: FoodMatch)
    /// No source has the food (2.4). Empty where a figure was asked for and no food named.
    case carbohydrate(food: String)
    /// Several quick adds share the name (9.3).
    case whichQuickAdd([Preset])

    /// The value's name in `Requests.json`, or what else was asked.
    public var name: String {
        switch self {
        case .units: "units"
        case .kind, .activityKind: "kind"
        case .glucose: "value"
        case .time: "time"
        case .whichFood: "which food"
        case .amount: "amount"
        case .carbohydrate: "carbohydrate"
        case .whichQuickAdd: "which quick add"
        }
    }
}

/// A request with everything it needs. A time of nil is the instant of storing (4.3).
public enum Understood: Equatable, Sendable {
    case dose(units: Int, kind: InsulinKind, time: Date?)
    case intake(SpokenIntake)
    case glucose(value: Double, time: Date?)
    case activity(kind: ActivityKind, minutes: Int?, time: Date?)

    /// The name of its request in `Requests.json`. A food whose phrase states its carbohydrate is `carbohydrate`.
    public var request: String {
        switch self {
        case .dose: "dose"
        case .intake(let intake): intake.spoken == nil ? "carbohydrate" : "food"
        case .glucose: "glucose"
        case .activity: "activity"
        }
    }

    public enum Draft: Sendable {
        case event(EventDraft)
        case reading(ReadingDraft)
    }

    /// What the entry sheet would write for the same values, at the time said or at `now`. `product`
    /// gives the name set for a kind of insulin. Throws `EntryError.outOfRange` as `HandEntry` does.
    public func draft(product: (InsulinKind) -> String?, now: Date) throws -> Draft {
        switch self {
        case .dose(let units, let kind, let time):
            return .event(try HandEntry.insulin(units: units, kind: kind, product: product(kind), time: time ?? now, now: now))
        case .intake(let intake):
            var draft = try HandEntry.intake(
                carbs: intake.carbs, protein: intake.protein, fat: intake.fat, alcohol: intake.alcohol, mark: intake.mark,
                time: intake.time ?? now, now: now
            )
            draft.detail[HandEntry.Key.food] = intake.name.map { .string($0) }
            draft.detail[HandEntry.Key.spoken] = intake.spoken.map { .string($0) }
            return .event(draft)
        case .glucose(let value, let time):
            return .reading(try HandEntry.glucose(value: value, time: time ?? now, now: now))
        case .activity(let kind, let minutes, let time):
            return .event(try HandEntry.activity(kind: kind, minutes: minutes, time: time ?? now, now: now))
        }
    }
}

public struct SpokenIntake: Equatable, Sendable {
    /// Whole grams.
    public var carbs: Int
    /// Whole grams; nil where the source gives none (2.5).
    public var protein: Int?, fat: Int?
    /// Standard drinks, from a quick add.
    public var alcohol: Double?
    /// The food matched, the quick add's name, or the name given with a stated figure.
    public var name: String?
    /// `HandEntry.manual`, or `HandEntry.quickAdd` for a quick add.
    public var mark: String
    /// Nil for a stated figure or a quick add.
    public var match: FoodMatch?
    /// The words of the food, as received (3.2); nil for a stated figure.
    public var spoken: String?
    public var time: Date?

    public init(
        carbs: Int, protein: Int? = nil, fat: Int? = nil, alcohol: Double? = nil, name: String? = nil,
        mark: String = HandEntry.manual, match: FoodMatch? = nil, spoken: String? = nil, time: Date? = nil
    ) {
        self.carbs = carbs
        self.protein = protein
        self.fat = fat
        self.alcohol = alcohol
        self.name = name
        self.mark = mark
        self.match = match
        self.spoken = spoken
        self.time = time
    }
}
