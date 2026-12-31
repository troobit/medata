import FoodLookup
import Foundation
import Records

/// What was asked for, from Siri's values or from dictated text, before anything is filled in or looked up
/// (voice design, A request and what it lacks). A time is the words received until the resolver reads it.
public enum SpokenRequest: Equatable, Sendable {
    case dose(units: Int?, kind: InsulinKind?, time: String?)
    /// `phrase` holds the food with its amount, as said.
    case food(phrase: String, place: String?, time: String?)
    case carbohydrate(grams: Int?, name: String?, time: String?)
    case glucose(value: Double?, time: String?)
    case activity(kind: ActivityKind?, minutes: Int?, time: String?)

    /// The words of the time said; nil where none was.
    public var time: String? {
        let said =
            switch self {
            case .dose(_, _, let time), .food(_, _, let time), .carbohydrate(_, _, let time), .glucose(_, let time),
                .activity(_, _, let time):
                time
            }
        return said.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 }
    }
}

/// The one value a request still needs. Siri asks for it alone; the sheet leaves its field empty.
public enum Missing: Equatable, Sendable {
    case units, kind, glucose, activityKind
    /// Not understood, or later than now.
    case time(said: String)
    case whichFood([FoodMatch])
    /// No usual serving, or a volume, and no weight said.
    case amount(of: FoodMatch)
    /// No source has the food, or the grams stated are missing or outside their range.
    case carbohydrate(food: String)
    /// Several quick adds share the name.
    case whichQuickAdd([Preset])
}

/// A request with everything it needs. A `time` of nil is the instant of storing.
public enum Understood: Equatable, Sendable {
    case dose(units: Int, kind: InsulinKind, time: Date?)
    case intake(SpokenIntake)
    case glucose(value: Double, time: Date?)
    case activity(kind: ActivityKind, minutes: Int?, time: Date?)

    /// What `draft` gives: an event, or for a glucose value a reading.
    public enum Draft: Sendable {
        case event(EventDraft)
        case reading(ReadingDraft)
    }

    /// What the entry sheet would write for the same values: `HandEntry`'s draft, at the time said or at `now`.
    /// Throws `EntryError.outOfRange` as `HandEntry` does. `product` gives the name set for a kind of insulin.
    /// A dose gives the draft of its event; its write is the saver's.
    public func draft(product: (InsulinKind) -> String?, now: Date) throws -> Draft {
        switch self {
        case .dose(let units, let kind, let time):
            return .event(try HandEntry.insulin(units: units, kind: kind, product: product(kind), time: time ?? now, now: now))
        case .intake(let intake):
            var draft = try HandEntry.intake(
                carbs: intake.carbs, protein: intake.protein, fat: intake.fat, alcohol: intake.alcohol, mark: intake.mark,
                time: intake.time ?? now, now: now
            )
            draft.detail[IntakeKey.spoken] = intake.spoken.map { .string($0) }
            draft.detail[IntakeKey.food] = intake.name.map { .string($0) }
            return .event(draft)
        case .glucose(let value, let time):
            return .reading(try HandEntry.glucose(value: value, time: time ?? now, now: now))
        case .activity(let kind, let minutes, let time):
            return .event(try HandEntry.activity(kind: kind, minutes: minutes, time: time ?? now, now: now))
        }
    }
}

public struct SpokenIntake: Equatable, Sendable {
    /// Whole grams: the stated figure, the match's carbohydrate rounded, or the quick add's.
    public var carbs: Int
    /// Nil where the source gives none.
    public var protein: Int?
    public var fat: Int?
    /// Standard drinks, from a quick add.
    public var alcohol: Double?
    /// The food matched, the quick add's name, or the name given with a stated figure.
    public var name: String?
    /// `HandEntry.manual`, or `HandEntry.quickAdd` for a quick add.
    public var mark: String
    /// Nil for a stated figure or a quick add.
    public var match: FoodMatch?
    /// The words of the food, as received.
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

    /// An intake of a looked-up food: the match's carbohydrate, protein and fat, each in whole grams, under the
    /// food's name. Nil where the match has no amount, so no figure. Voice does no other arithmetic on a food.
    public init?(of match: FoodMatch, spoken: String?, time: Date?) {
        guard let carbohydrate = match.carbohydrate else { return nil }
        self.init(
            carbs: Self.whole(carbohydrate), protein: match.protein.map(Self.whole), fat: match.fat.map(Self.whole),
            name: match.food, match: match, spoken: spoken, time: time
        )
    }

    /// Whole grams, half away from zero, as `MealState.whole` rounds.
    static func whole(_ value: Double) -> Int {
        Int(value.rounded())
    }
}

/// A number as said, brought to the value a record takes, or nil where no record takes it. The ranges are `HandEntry`'s.
enum SpokenValue {
    /// A whole number inside `range`.
    static func whole(_ number: Double, in range: ClosedRange<Int>) -> Int? {
        guard let whole = Int(exactly: number), range ~= whole else { return nil }
        return whole
    }

    /// mmol/L to one decimal place, half away from zero, inside 1.0 to 30.0.
    static func glucose(_ value: Double) -> Double? {
        let tenths = (value * 10).rounded()
        guard let whole = Int(exactly: tenths), HandEntry.glucoseTenths ~= whole else { return nil }
        return tenths / 10
    }
}
