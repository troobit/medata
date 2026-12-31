import FoodLookup
import Foundation
import Records

public enum Resolution: Equatable, Sendable {
    case complete(Understood)
    case needs(Missing)
}

/// Fills a request in, looks a food up, and says what is still missing (voice design, Resolving). Siri, a
/// shortcut and dictation all pass through `resolve`, so the three cannot differ. It writes nothing.
public struct VoiceResolver: Sendable {
    /// What the user chose where a request needed a choice.
    public enum Choice: Equatable, Sendable {
        case food(FoodMatch)
        case quickAdd(Preset)
        /// Takes the place of the amount said, and the food is looked up again with it.
        case amount(FoodAmount)
    }

    private let lookup: (any FoodLookingUp)?
    private let presets: Presets
    private let settings: VoiceSettings.Store
    private let now: @Sendable () -> Date
    private let zone: @Sendable () -> TimeZone

    /// `lookup` is nil where the app has none; a food is then one no source has.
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

    /// The first row of the design's table that applies gives the result.
    public func resolve(_ request: SpokenRequest, choosing: Choice? = nil) async -> Resolution {
        let time = time(of: request)
        if let said = request.time, time == nil { return .needs(.time(said: said)) }

        switch request {
        case .dose(let units, let kind, _):
            guard let units, HandEntry.units ~= units else { return .needs(.units) }
            guard let kind = self.kind(said: kind) else { return .needs(.kind) }
            return .complete(.dose(units: units, kind: kind, time: time))
        case .carbohydrate(let grams, let name, _):
            return stated(grams, name: name, time: time)
        case .food(let phrase, let place, _):
            return await food(phrase, at: place, time: time, choosing: choosing)
        case .glucose(let value, _):
            guard let value = value.flatMap(SpokenValue.glucose) else { return .needs(.glucose) }
            return .complete(.glucose(value: value, time: time))
        case .activity(let kind, let minutes, _):
            guard let kind else { return .needs(.activityKind) }
            return .complete(.activity(kind: kind, minutes: minutes, time: time))
        }
    }

    /// The kind of a dose: the one said, or bolus where none was and the switch is on. The switch is read only
    /// where no kind was said: a kind that is said always wins (1.5).
    public func kind(said: InsulinKind?) -> InsulinKind? {
        said ?? (settings.read().bolusWhenNoKind ? .bolus : nil)
    }

    /// The instant of the time the request states. Nil where none was said, and where what was said is not
    /// understood or is later than now, which `resolve` reports as `needs(.time)` (4.3).
    public func time(of request: SpokenRequest) -> Date? {
        guard let said = request.time else { return nil }
        let now = now()
        guard let read = SpokenTime.parse(said, now: now, zone: zone()), read <= now else { return nil }
        return read
    }

    // MARK: Private

    /// A stated figure is recorded as it is; nothing is looked up (2.3).
    private func stated(_ grams: Int?, name: String?, time: Date?) -> Resolution {
        guard let grams, HandEntry.carbs ~= grams else { return .needs(.carbohydrate(food: name ?? "")) }
        return .complete(.intake(SpokenIntake(carbs: grams, name: name, time: time)))
    }

    private func food(_ phrase: String, at place: String?, time: Date?, choosing: Choice?) async -> Resolution {
        var (question, statedCarbohydrate) = FoodPhrase.parse(phrase)
        if let statedCarbohydrate { return stated(statedCarbohydrate, name: nil, time: time) }

        let match: FoodMatch
        switch choosing {
        case .quickAdd(let preset):
            return .complete(.intake(quickAdd(preset, question, phrase, time)))
        case .food(let chosen):
            match = chosen
        case .amount, nil:
            if case .amount(let amount) = choosing { question.amount = amount }
            switch await lookup?.answers(to: [question], at: place).first {
            case .match(let found): match = found
            case .choice(let matches): return .needs(.whichFood(matches))
            case FoodAnswer.none?, nil: return .needs(.carbohydrate(food: question.food))
            }
        }

        if match.source.kind == .quickAdd {
            // The record takes the preset's own values, as a tap on it gives (9.3).
            let named = presets.all().filter { $0.name == match.food }
            if named.count > 1 { return .needs(.whichQuickAdd(named)) }
            if let preset = named.first { return .complete(.intake(quickAdd(preset, question, phrase, time))) }
        }
        guard let intake = SpokenIntake(of: match, spoken: phrase, time: time) else { return .needs(.amount(of: match)) }
        return .complete(.intake(intake))
    }

    /// The preset's values, each times the count said of it (`two pints`). A weight, or a count of a measure
    /// (`30 ml of`, `two slices of`), changes nothing: a quick add has neither to scale by.
    private func quickAdd(_ preset: Preset, _ question: FoodQuestion, _ phrase: String, _ time: Date?) -> SpokenIntake {
        var count = 1.0
        if case .count(let said, nil) = question.amount { count = said }
        return SpokenIntake(
            carbs: Self.whole(Double(preset.carbs) * count), protein: preset.protein.map { Self.whole(Double($0) * count) },
            fat: preset.fat.map { Self.whole(Double($0) * count) }, alcohol: preset.alcohol.map { ($0 * count * 10).rounded() / 10 },
            name: preset.name, mark: HandEntry.quickAdd, spoken: phrase, time: time
        )
    }

    private static func whole(_ value: Double) -> Int {
        SpokenIntake.whole(value)
    }
}
