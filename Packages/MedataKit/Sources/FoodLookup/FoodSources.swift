import Estimation
import Foundation
import Records

/// A source on the phone, which answers at once.
protocol PhoneSource: Sendable {
    /// Every match for the question, best first; empty where the source does not have the food.
    func matches(_ question: FoodQuestion) -> [FoodMatch]
}

/// The user's quick adds, by name (lookup 3.1). Each figure is for one serving, of no known weight.
struct QuickAddSource: PhoneSource {
    private let presets: Presets

    init(presets: Presets) {
        self.presets = presets
    }

    /// The quick adds whose names have exactly the question's words, read now. A question in grams
    /// or in a named unit passes them by.
    func matches(_ question: FoodQuestion) -> [FoodMatch] {
        let words = FoodIndex.words(question.food).sorted()
        guard !words.isEmpty else { return [] }
        let count: Double
        switch question.amount {
        case nil: count = 1
        case .count(let number, of: nil): count = number
        case .grams, .count: return []
        }
        let source = FoodSource(kind: .quickAdd, name: "Quick add")
        let amount = count > 0 ? MatchedAmount(servings: count, grams: nil, isStated: question.amount != nil, source: source) : nil
        return presets.all().filter { FoodIndex.words($0.name).sorted() == words }.map { preset in
            FoodMatch(
                food: preset.name, figure: .perServing(Double(preset.carbs)),
                protein: preset.protein.map { .perServing(Double($0)) }, fat: preset.fat.map { .perServing(Double($0)) },
                source: source, amount: amount
            )
        }
    }
}

/// The bundled food database, per 100 g.
struct DatabaseSource: PhoneSource {
    private let index: FoodIndex

    init(index: FoodIndex) {
        self.index = index
    }

    /// The foods the description names; asked by volume, the drinks among them (lookup 1.3).
    func matches(_ question: FoodQuestion) -> [FoodMatch] {
        var foods = index.foods(named: question.food)
        if case .count(_, let unit?) = question.amount, millilitres(in: unit) != nil {
            foods = foods.filter { $0.kind == .liquid }
        }
        return foods.map { food in
            // Protein and fat only from the record the carbohydrate is from (2.6).
            func same(_ figure: Sourced<Double>) -> NutrientFigure? {
                figure.source == food.carbohydrate.source ? .per100Grams(figure.value) : nil
            }
            return FoodMatch(
                food: food.name, figure: .per100Grams(food.carbohydrate.value), protein: same(food.protein), fat: same(food.fat),
                source: FoodSource(kind: .table, name: food.carbohydrate.source), amount: amount(question.amount, of: food)
            )
        }
    }
}

/// The amount a food of the database is worked out for, or nil where it is missing (2.3).
func amount(_ asked: FoodAmount?, of food: Food) -> MatchedAmount? {
    amount(asked, unit: food.serving, usual: food.usual, density: food.kind == .liquid ? food.density : nil)
}

/// The amount asked for, from the weights a food has: its household unit, its usual serving, and for
/// a drink its density. Nil where the user's amount cannot be turned into grams, or is none or less.
func amount(
    _ asked: FoodAmount?, unit serving: Serving? = nil, usual: Sourced<Double>?, density: Sourced<Double>? = nil
) -> MatchedAmount? {
    func table(_ name: String) -> FoodSource { FoodSource(kind: .table, name: name) }
    func usualServings(_ count: Double) -> MatchedAmount? {
        usual.map { MatchedAmount(servings: count, grams: count * $0.value, isStated: asked != nil, source: table($0.source)) }
    }
    switch asked {
    case nil:
        return usualServings(1)
    case .grams(let grams):
        return grams > 0 ? MatchedAmount(grams: grams, isStated: true, source: nil) : nil
    case .count(let count, of: nil):
        return count > 0 ? usualServings(count) : nil
    case .count(let count, of: let unit?):
        guard count > 0 else { return nil }
        let words = FoodIndex.words(unit)
        if let serving, words == FoodIndex.words(serving.unit) || words == FoodIndex.words(serving.plural) {
            return MatchedAmount(servings: count, grams: count * serving.gramsPerUnit, isStated: true, source: table(serving.source))
        }
        guard let density, let each = millilitres(in: unit) else { return nil }
        return MatchedAmount(
            grams: count * each * density.value, isStated: true, source: table(density.source), millilitres: count * each
        )
    }
}

/// The millilitres in one of a unit of volume (lookup 1.3); nil for a unit that is not a volume. The
/// pint is the imperial one.
private func millilitres(in unit: String) -> Double? {
    switch FoodIndex.words(unit).joined(separator: " ") {
    case "ml", "millilitre": 1
    case "l", "litre": 1000
    case "pint": 568
    case "half pint": 284
    default: nil
    }
}
