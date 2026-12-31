import Estimation
import Foundation
import GRDB
import Records

/// A source of figures on the phone.
protocol PhoneSource: Sendable {
    /// Every match for the question, best first; empty where the source does not have the food.
    func matches(_ question: FoodQuestion) -> [FoodMatch]
}

/// The user's quick adds, read at each call. One has no weight, so grams and a named unit pass it by.
struct QuickAddSource: PhoneSource {
    let presets: Presets

    func matches(_ question: FoodQuestion) -> [FoodMatch] {
        let servings: Double
        switch question.amount {
        case nil: servings = 1
        case .count(let count, of: nil): servings = count
        case .grams, .count: return []
        }
        let words = FoodIndex.words(question.food)
        guard !words.isEmpty else { return [] }
        let source = FoodSource(kind: .quickAdd, name: "Quick add")
        let amount = isAmount(servings)
            ? MatchedAmount(servings: servings, grams: nil, isStated: question.amount != nil, source: source) : nil
        return presets.all().filter { FoodIndex.words($0.name) == words }.map { preset in
            FoodMatch(
                food: preset.name, figure: .perServing(Double(preset.carbs)),
                protein: preset.protein.map { .perServing(Double($0)) }, fat: preset.fat.map { .perServing(Double($0)) },
                // A quick add holds standard drinks of 10 g.
                alcohol: preset.alcohol.map { .perServing($0 * 10) },
                source: source, amount: amount
            )
        }
    }
}

/// The food database in the app.
struct DatabaseSource: PhoneSource {
    let index: FoodIndex

    func matches(_ question: FoodQuestion) -> [FoodMatch] {
        var foods = index.foods(named: question.food)
        if case .count(_, of: let unit?) = question.amount, millilitres(in: unit) != nil {
            // Only drinks have a volume. Where there is none the foods stay, each with its amount missing (1.3).
            let drinks = foods.filter { $0.kind == .liquid }
            if !drinks.isEmpty { foods = drinks }
        }
        // A marked trace is a drink with alcohol whose makers give a figure where the table gives none (2.9).
        return foods.compactMap { match($0, for: question) }
    }

    /// The food of this name for the question's amount, where the database still has it.
    func match(named name: String, for question: FoodQuestion) -> FoodMatch? {
        index.foods(named: name).first { $0.name == name }.flatMap { match($0, for: question) }
    }

    private func match(_ food: Food, for question: FoodQuestion) -> FoodMatch? {
        guard food.carbohydrate.trace != true else { return nil }
        // Protein, fat and alcohol only from the record the carbohydrate is from (2.6).
        func figure(_ nutrient: Sourced<Double>) -> NutrientFigure? {
            nutrient.source == food.carbohydrate.source ? .per100Grams(nutrient.value) : nil
        }
        return FoodMatch(
            food: food.name, figure: .per100Grams(food.carbohydrate.value), protein: figure(food.protein), fat: figure(food.fat),
            alcohol: food.alcohol.flatMap(figure), source: .table(food.carbohydrate.source + ", as monosaccharide"),
            amount: amount(question.amount, of: food)
        )
    }
}

/// The user's own earlier records, by the `lookup` entry each keeps (3.4). Nothing else remembers an answer, so a
/// deleted record is forgotten here.
struct EarlierSource {
    let log: EventLog
    let database: DatabaseSource

    /// The answer of the newest record of the same words and place that can be given again.
    func match(_ question: FoodQuestion, at place: String?, in db: Database) throws -> FoodMatch? {
        let place = FoodIndex.words(place ?? "")
        // The words are letters and digits, which JSON writes as they are.
        let newest = try log.newestIntake(holding: "\"asked\":\"\(question.asked)\"", in: db) {
            answer(to: question, at: place, from: $0) != nil
        }
        return newest.flatMap { answer(to: question, at: place, from: $0) }
    }

    private func answer(to question: FoodQuestion, at place: [String], from event: Event) -> FoodMatch? {
        guard case .array(let entries)? = event.detail["lookup"] else { return nil }
        return entries.lazy.compactMap { entry -> FoodMatch? in
            guard case .object(let values) = entry, values["asked"]?.text == question.asked,
                  FoodIndex.words(values["place"]?.text ?? "") == place, let kept = FoodMatch(detail: entry)
            else { return nil }
            switch kept.source.kind {
            case .quickAdd, .estimate: return nil
            case .table where kept.source.page == nil: return database.match(named: kept.food, for: question)
            case .table, .publisher, .model: return OnlineFood(kept).match(for: question)
            }
        }.first
    }
}

private extension OnlineFood {
    /// A food as an earlier answer kept it. Its serving is that of the amount kept, unless the user said the grams.
    init(_ kept: FoodMatch) {
        self.init(
            name: kept.food, source: kept.source, figure: kept.figure,
            servingGrams: kept.amount.flatMap { amount in amount.source == nil ? nil : amount.grams.map { $0 / amount.servings } }
        )
    }
}

extension OnlineFood {
    func match(for question: FoodQuestion) -> FoodMatch {
        FoodMatch(food: name, figure: figure, protein: protein, fat: fat, source: source, amount: amount(question.amount, of: self))
    }
}

/// The amount a food is worked out for, or nil where it is missing (2.3).
func amount(_ asked: FoodAmount?, of food: Food) -> MatchedAmount? {
    switch asked {
    case nil:
        return food.usual.map { MatchedAmount(grams: $0.value, isStated: false, source: .table($0.source)) }
    case .grams(let grams):
        return isAmount(grams) ? MatchedAmount(grams: grams, isStated: true, source: nil) : nil
    case .count(let count, of: let unit):
        guard isAmount(count) else { return nil }
        if let serving = food.serving, unit.map(serving.isNamed) ?? serving.isPiece(of: food) {
            return MatchedAmount(servings: count, grams: count * serving.gramsPerUnit, isStated: true, source: .table(serving.source))
        }
        guard let unit else {
            return food.usual.map {
                MatchedAmount(servings: count, grams: count * $0.value, isStated: true, source: .table($0.source))
            }
        }
        guard food.kind == .liquid, let millilitres = millilitres(in: unit).map({ count * $0 }) else { return nil }
        return MatchedAmount(
            grams: millilitres * food.density.value, isStated: true, source: .table(food.density.source), millilitres: millilitres
        )
    }
}

/// The amount an online food is worked out for. Its one serving is the source's own.
func amount(_ asked: FoodAmount?, of food: OnlineFood) -> MatchedAmount? {
    let weight = food.servingGrams.flatMap { isAmount($0) ? $0 : nil }
    var isPerServing = false
    if case .perServing = food.figure { isPerServing = true }
    let servings: Double
    switch asked {
    case nil:
        servings = 1
    case .count(let count, of: nil):
        servings = count
    case .count:
        return nil
    case .grams(let grams):
        guard isAmount(grams) else { return nil }
        guard isPerServing else { return MatchedAmount(grams: grams, isStated: true, source: nil) }
        // The figure is for a serving, so the grams are a part of one or several; with no weight that cannot be told.
        guard let weight else { return nil }
        return MatchedAmount(servings: grams / weight, grams: grams, isStated: true, source: food.source)
    }
    guard isAmount(servings), isPerServing || weight != nil else { return nil }
    return MatchedAmount(servings: servings, grams: weight.map { servings * $0 }, isStated: asked != nil, source: food.source)
}

private func isAmount(_ value: Double) -> Bool {
    value > 0 && value.isFinite
}

/// The volume of one of a unit, compared as words; nil for a unit that is no volume (1.3). The pint is the imperial one.
private func millilitres(in unit: String) -> Double? {
    switch FoodIndex.words(unit) {
    case ["ml"], ["millilitre"]: 1
    case ["l"], ["litre"]: 1000
    case ["pint"]: 568
    case ["half", "pint"]: 284
    default: nil
    }
}

private extension Serving {
    func isNamed(_ unit: String) -> Bool {
        [self.unit, plural].map(FoodIndex.words).contains(FoodIndex.words(unit))
    }

    /// Whether the food comes in this unit, as boiled potato does in potatoes: every word of the unit is in its name.
    func isPiece(of food: Food) -> Bool {
        Set(FoodIndex.words(unit)).isSubset(of: FoodIndex.words(food.name))
    }
}

private extension FoodSource {
    static func table(_ name: String) -> FoodSource {
        FoodSource(kind: .table, name: name)
    }
}
