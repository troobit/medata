import Foundation
import Records

/// A match as one object of the array under `lookup` in an event's `detail`: the carbohydrate's figure, the amount and
/// where both were found (2.7). Protein and fat are kept in the event's own fields, so a match read back has neither.
extension FoodMatch {
    public var detail: Detail.Value {
        var values: [String: Detail.Value] = ["food": .string(food), "source": source.detail]
        switch figure {
        case .per100Grams(let value): values["per_100_g"] = .number(value)
        case .perServing(let value): values["per_serving"] = .number(value)
        case .per100Millilitres(let value): values["per_100_ml"] = .number(value)
        }
        if let amount {
            values["servings"] = .number(amount.servings)
            values["grams"] = amount.grams.map(Detail.Value.number)
            values["stated"] = .bool(amount.isStated)
            values["amount_source"] = amount.source?.detail
            values["millilitres"] = amount.millilitres.map(Detail.Value.number)
        }
        return .object(values)
    }

    /// Nil where the value is not one `detail` writes.
    public init?(detail: Detail.Value) {
        guard case .object(let values) = detail, let food = values["food"]?.text,
              let source = values["source"].flatMap(FoodSource.init(detail:))
        else { return nil }
        let figure: NutrientFigure
        switch (values["per_100_g"]?.number, values["per_serving"]?.number, values["per_100_ml"]?.number) {
        case (let value?, nil, nil): figure = .per100Grams(value)
        case (nil, let value?, nil): figure = .perServing(value)
        case (nil, nil, let value?): figure = .per100Millilitres(value)
        default: return nil
        }
        var amount: MatchedAmount?
        if let servings = values["servings"]?.number {
            guard case .bool(let isStated)? = values["stated"] else { return nil }
            let from = values["amount_source"].map(FoodSource.init(detail:))
            // A source that is there and cannot be read is not the same as none, which is grams the user stated.
            if case .some(.none) = from { return nil }
            amount = MatchedAmount(
                servings: servings, grams: values["grams"]?.number, isStated: isStated, source: from ?? nil,
                millilitres: values["millilitres"]?.number
            )
        }
        self.init(food: food, figure: figure, source: source, amount: amount)
    }
}

private extension FoodSource {
    var detail: Detail.Value {
        var values: [String: Detail.Value] = ["kind": .string(kind.rawValue), "name": .string(name)]
        values["page"] = (page?.absoluteString).map(Detail.Value.string)
        values["read"] = (read?.formatted(.iso8601)).map(Detail.Value.string)
        return .object(values)
    }

    init?(detail: Detail.Value) {
        guard case .object(let values) = detail, let kind = (values["kind"]?.text).flatMap(Kind.init), let name = values["name"]?.text
        else { return nil }
        self.init(
            kind: kind, name: name, page: (values["page"]?.text).flatMap { URL(string: $0) },
            read: (values["read"]?.text).flatMap { try? Date($0, strategy: .iso8601) }
        )
    }
}

private extension Detail.Value {
    var text: String? {
        if case .string(let text) = self { text } else { nil }
    }

    var number: Double? {
        if case .number(let number) = self { number } else { nil }
    }
}
