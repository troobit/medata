import Foundation
import Records

/// A match as a value of an event's `detail`, so that its working can be shown again from the record
/// (lookup 2.5, 2.7). An asker keeps the values as an array under the key `lookup`, one for each food.
/// It holds the carbohydrate's figures: protein and fat go in the intake's own fields (records 3.2).
extension FoodMatch {
    public var detail: Detail.Value {
        var kept = Kept(food: food, source: source)
        switch figure {
        case .per100Grams(let value): kept.per100Grams = value
        case .perServing(let value): kept.perServing = value
        }
        if let amount {
            kept.servings = amount.servings
            kept.grams = amount.grams
            kept.stated = amount.isStated
            kept.amountSource = amount.source
            kept.millilitres = amount.millilitres
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        // Text, finite numbers and addresses always encode, and read back as a value.
        let value = try? JSONDecoder().decode(Detail.Value.self, from: encoder.encode(kept))
        return value ?? .null
    }

    /// Nil where the value is not a match as this build writes one.
    public init?(detail: Detail.Value) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? JSONEncoder().encode(detail), let kept = try? decoder.decode(Kept.self, from: data) else {
            return nil
        }
        let figure: NutrientFigure
        switch (kept.per100Grams, kept.perServing) {
        case (let value?, nil): figure = .per100Grams(value)
        case (nil, let value?): figure = .perServing(value)
        default: return nil
        }
        var amount: MatchedAmount?
        switch (kept.servings, kept.stated) {
        case (let servings?, let stated?):
            amount = MatchedAmount(
                servings: servings, grams: kept.grams, isStated: stated, source: kept.amountSource, millilitres: kept.millilitres
            )
        case (nil, nil): break
        default: return nil
        }
        self.init(food: kept.food, figure: figure, source: kept.source, amount: amount)
    }

    /// The object's keys (lookup design, Data Models).
    private struct Kept: Codable {
        var food: String
        var per100Grams: Double?
        var perServing: Double?
        var source: FoodSource
        var servings: Double?
        var grams: Double?
        var stated: Bool?
        var amountSource: FoodSource?
        var millilitres: Double?

        enum CodingKeys: String, CodingKey {
            case food, source, servings, grams, stated, millilitres
            case per100Grams = "per_100_g"
            case perServing = "per_serving"
            case amountSource = "amount_source"
        }
    }
}
