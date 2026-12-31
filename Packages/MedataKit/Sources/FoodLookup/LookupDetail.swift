import Estimation
import Foundation
import Records

/// A match as one object of the array under `lookup` in an event's `detail`: the carbohydrate's figure, the amount and
/// where both were found (2.7), with the words asked and the place, by which it answers them again (3.4). Protein and fat are kept in the event's own fields, so a match read back has neither.
extension FoodMatch {
    /// The match as the answer to `question`, asked with `place` where one was named.
    public func detail(asked question: FoodQuestion, place: String?) -> Detail.Value {
        var values: [String: Detail.Value] = [
            "food": .string(food), "source": source.detail, "asked": .string(question.asked), figure.key: .number(figure.value),
        ]
        values["place"] = place.flatMap { FoodIndex.words($0).isEmpty ? nil : .string($0) }
        if let alcoholFigure { values["alcohol_" + alcoholFigure.key] = .number(alcoholFigure.value) }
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
        let figures = NutrientFigure.kept(in: values)
        guard let figure = figures.first, figures.count == 1 else { return nil }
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
        self.init(food: food, figure: figure, alcohol: NutrientFigure.kept(in: values, "alcohol_").first, source: source, amount: amount)
    }
}

extension FoodQuestion {
    /// The words as they are compared, by which a record's entry is found again.
    var asked: String { FoodIndex.words(food).joined(separator: " ") }
}

private extension NutrientFigure {
    var key: String {
        switch self {
        case .per100Grams: "per_100_g"
        case .perServing: "per_serving"
        case .per100Millilitres: "per_100_ml"
        }
    }

    var value: Double {
        switch self {
        case .per100Grams(let value), .perServing(let value), .per100Millilitres(let value): value
        }
    }

    /// The figures there are, each under its key after `prefix`. An entry has one.
    static func kept(in values: [String: Detail.Value], _ prefix: String = "") -> [NutrientFigure] {
        [NutrientFigure.per100Grams, perServing, per100Millilitres].compactMap { figure in
            values[prefix + figure(0).key]?.number.map(figure)
        }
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

extension Detail.Value {
    var text: String? {
        if case .string(let text) = self { text } else { nil }
    }

    var number: Double? {
        if case .number(let number) = self { number } else { nil }
    }
}
