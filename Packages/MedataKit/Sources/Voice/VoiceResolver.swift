import FoodLookup
import Foundation
import Records

public enum Resolution: Equatable, Sendable {
    case complete(Understood)
    case needs(Missing)
}

/// Fills in what was not said, looks a food up, and says the one value still missing. Siri, a
/// shortcut and dictation all pass through it, so they cannot differ. It writes nothing.
public struct VoiceResolver: Sendable {
    /// The user's answer to `whichFood`, `whichQuickAdd` or `amount`.
    public enum Choice: Equatable, Sendable {
        case food(FoodMatch)
        case quickAdd(Preset)
        /// The match is the one the amount was asked for, so nothing is looked up a second time.
        case amount(FoodAmount, of: FoodMatch)
    }

    private let lookup: (any FoodLookingUp)?
    private let presets: Presets
    private let settings: VoiceSettings.Store
    private let now: @Sendable () -> Date
    private let zone: @Sendable () -> TimeZone

    public init(
        lookup: (any FoodLookingUp)?, presets: Presets, settings: VoiceSettings.Store, now: @escaping @Sendable () -> Date,
        zone: @escaping @Sendable () -> TimeZone = { .current }
    ) {
        self.lookup = lookup
        self.presets = presets
        self.settings = settings
        self.now = now
        self.zone = zone
    }

    public func resolve(_ request: SpokenRequest, choosing: Choice? = nil) async -> Resolution {
        let time = time(of: request)
        if time == nil, let said = request.saidTime { return .needs(.time(said: said)) }

        switch request {
        case .dose(let units, let kind, _):
            guard let units, HandEntry.units ~= units else { return .needs(.units) }
            guard let kind = self.kind(kind) else { return .needs(.kind) }
            return .complete(.dose(units: units, kind: kind, time: time))
        case .food(let phrase, let place, _):
            return await food(phrase, at: place, time: time, choosing: choosing)
        case .carbohydrate(let grams, let name, _):
            return stated(grams, name: name, time: time)
        case .glucose(let value, _):
            guard let value = value.flatMap(Self.reading) else { return .needs(.glucose) }
            return .complete(.glucose(value: value, time: time))
        case .activity(let kind, let minutes, _):
            guard let kind else { return .needs(.activityKind) }
            return .complete(.activity(kind: kind, minutes: minutes, time: time))
        }
    }

    /// The time said; nil where none was, or where it is not understood or is later than now (4.3).
    public func time(of request: SpokenRequest) -> Date? {
        let now = now()
        return request.saidTime.flatMap { SpokenTime.parse($0, now: now, zone: zone()) }.flatMap { $0 <= now ? $0 : nil }
    }

    /// The kind said, or the one the switch gives where none was (1.5).
    public func kind(_ said: InsulinKind?) -> InsulinKind? {
        said ?? (settings.read().bolusWhenNoKind ? .bolus : nil)
    }

    /// A glucose value to one decimal place, half away from zero; nil outside its range (records 6.1).
    static func reading(_ value: Double) -> Double? {
        guard let tenths = Int(exactly: (value * 10).rounded()), HandEntry.glucoseTenths ~= tenths else { return nil }
        return Double(tenths) / 10
    }

    /// A figure the user stated; nothing is looked up (2.3).
    private func stated(_ grams: Int?, name: String?, time: Date?) -> Resolution {
        let name = name.said
        guard let grams, HandEntry.carbs ~= grams else { return .needs(.carbohydrate(food: name ?? "")) }
        return .complete(.intake(SpokenIntake(carbs: grams, name: name, time: time)))
    }

    private func food(_ phrase: String, at place: String?, time: Date?, choosing: Choice?) async -> Resolution {
        let (question, grams) = FoodPhrase.parse(phrase)
        if let grams { return stated(grams, name: question.food, time: time) }

        switch choosing {
        case .food(let match):
            return settle(match, question, phrase, time)
        case .amount(let amount, var match):
            match.amount = matched(amount, of: match)
            return settle(match, question, phrase, time)
        case .quickAdd(let preset):
            return .complete(.intake(intake(preset, question, phrase, time)))
        case nil:
            break
        }

        guard let lookup, !question.food.isEmpty else { return .needs(.carbohydrate(food: question.food)) }
        switch await lookup.answers(to: [question], at: place.said).first ?? .none {
        case .match(let match): return settle(match, question, phrase, time)
        case .choice(let matches): return .needs(.whichFood(matches))
        case .none: return .needs(.carbohydrate(food: question.food))
        }
    }

    /// The one food that is meant, as an intake.
    private func settle(_ match: FoodMatch, _ question: FoodQuestion, _ phrase: String, _ time: Date?) -> Resolution {
        if match.source.kind == .quickAdd {
            let named = presets.all().filter { $0.name == match.food }
            if named.count > 1 { return .needs(.whichQuickAdd(named)) }
            if let preset = named.first { return .complete(.intake(intake(preset, question, phrase, time))) }
        }
        guard let carbohydrate = match.carbohydrate else { return .needs(.amount(of: match)) }
        return .complete(.intake(SpokenIntake(
            carbs: whole(carbohydrate), protein: match.protein.map(whole), fat: match.fat.map(whole), name: match.food,
            match: match, spoken: phrase, time: time
        )))
    }

    /// A quick add's values, as a tap on it gives, times the count said (9.3).
    private func intake(_ preset: Preset, _ question: FoodQuestion, _ phrase: String, _ time: Date?) -> SpokenIntake {
        let count = if case .count(let count, of: nil) = question.amount { count } else { 1.0 }
        func times(_ value: Int) -> Int { whole(Double(value) * count) }
        return SpokenIntake(
            carbs: times(preset.carbs), protein: preset.protein.map(times), fat: preset.fat.map(times),
            alcohol: preset.alcohol.map { ($0 * count * 10).rounded() / 10 }, name: preset.name, mark: HandEntry.quickAdd,
            spoken: phrase, time: time
        )
    }

    /// The amount the user gave for a match, which had none or another. Only a weight answers for a
    /// figure per 100 g, and only a count for one per serving, unless the serving's weight is known;
    /// anything else is asked for again.
    private func matched(_ amount: FoodAmount, of match: FoodMatch) -> MatchedAmount? {
        // The servings a new weight is, so that a figure per serving follows it too.
        if case .grams(let grams) = amount, let given = match.amount, let weight = given.grams, weight > 0 {
            return MatchedAmount(servings: given.servings * grams / weight, grams: grams, isStated: true, source: nil)
        }
        return switch (amount, match.figure) {
        case (.grams(let grams), .per100Grams): MatchedAmount(grams: grams, isStated: true, source: nil)
        case (.count(let count, of: nil), .perServing):
            MatchedAmount(servings: count, grams: nil, isStated: true, source: match.source)
        default: nil
        }
    }

    /// Whole grams, half away from zero.
    private func whole(_ value: Double) -> Int { Int(value.rounded()) }
}

extension SpokenRequest {
    /// The words said for the time; nil where none were.
    public var saidTime: String? {
        switch self {
        case .dose(_, _, let time), .food(_, _, let time), .carbohydrate(_, _, let time), .glucose(_, let time),
             .activity(_, _, let time):
            time.said
        }
    }

    /// The request with no time said, for a caller that has read the time itself.
    public var untimed: SpokenRequest {
        switch self {
        case .dose(let units, let kind, _): .dose(units: units, kind: kind, time: nil)
        case .food(let phrase, let place, _): .food(phrase: phrase, place: place, time: nil)
        case .carbohydrate(let grams, let name, _): .carbohydrate(grams: grams, name: name, time: nil)
        case .glucose(let value, _): .glucose(value: value, time: nil)
        case .activity(let kind, let minutes, _): .activity(kind: kind, minutes: minutes, time: nil)
        }
    }
}

extension String? {
    /// Nil for a value handed over empty, which was not said.
    fileprivate var said: String? {
        flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }
}
