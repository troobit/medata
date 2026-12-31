import Estimation
import Foundation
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
        return foods.filter { $0.carbohydrate.trace != true }.map { food in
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
