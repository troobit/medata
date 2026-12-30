import Estimation
import FoodLookup
import Foundation
import Platform

/// The remote model the user has set up, asked for a food's published figures and the page it read them on
/// (lookup design, Online).
public struct ModelFoodSource: OnlineFoodSource {
    private let selected: @Sendable () -> (model: RemoteModel, key: String)?
    private let configuration: URLSessionConfiguration
    private let log: Log

    /// `selected` is read at each call: the model and its key, or nil while remote estimation is off or has no
    /// key, and then no request is made. `configuration` is replaced in tests.
    public init(
        selected: @escaping @Sendable () -> (model: RemoteModel, key: String)?, configuration: URLSessionConfiguration = .ephemeral,
        log: Log = Log(category: "lookup")
    ) {
        self.selected = selected
        self.configuration = configuration
        self.log = log
    }

    public func foods(named words: [String], place: [String]?) async -> [OnlineFood] {
        guard let (model, key) = selected() else { return [] }
        let request = FoodFigureRequest(food: words.joined(separator: " "), place: place?.joined(separator: " "))
        let reply = await ProviderClient(provider: model.provider, key: key, configuration: configuration).ask(request, of: model)
        guard reply.outcome == .answered else { return failed(reply.outcome) }
        guard model.isNamed(by: reply.reportedModel), let body = reply.body,
              let answer = try? JSONDecoder().decode(FoodFigureAnswer.self, from: Data(body.utf8)) else { return failed(.invalid) }
        return answer.foods.compactMap { food in
            guard let found = OnlineFood(food, tag: model.tag) else { return nil }
            if let place, found.source.kind == .model, !holds(food.publisher, place) { return nil }
            return found
        }
    }

    private func failed(_ outcome: RemoteOutcome) -> [OnlineFood] {
        log.lookupFailed(source: "model", code: outcome.rawValue)
        return []
    }
}

private extension OnlineFood {
    /// Nil for a food with no name or no possible carbohydrate figure, and for a page with no publisher (2.2).
    init?(_ food: FoodFigureAnswer.Food, tag: String) {
        let serving = food.servingGrams.flatMap { $0 > 0 ? $0 : nil }
        func figure(_ value: Double?) -> NutrientFigure? {
            guard let value, value >= 0 else { return nil }
            switch food.per {
            case .hundredGrams: return value.per100Grams
            // A serving cannot hold more than its own weight.
            case .serving: return value <= serving ?? .infinity ? .perServing(value) : nil
            }
        }
        let publisher = food.publisher?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let source: FoodSource
        if let page = food.page.flatMap(URL.init(string:)), page.scheme?.lowercased() == "https", page.host() != nil {
            guard !publisher.isEmpty else { return nil }
            source = FoodSource(kind: .model, name: "\(publisher), read by \(tag)", page: page)
        } else {
            source = FoodSource(kind: .estimate, name: "Estimate by \(tag)")
        }
        guard !food.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let carbohydrate = figure(food.carbohydrate) else { return nil }
        self.init(
            name: food.name, source: source, figure: carbohydrate, protein: figure(food.protein), fat: figure(food.fat), servingGrams: serving
        )
    }
}
