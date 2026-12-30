import Estimation
import FoodLookup
import Foundation
import Platform

/// The model the user set up for remote estimation, asked for a food's published figures and the
/// page it read them on (lookup 2.2, 3.3). It supplies figures and does no arithmetic.
public struct ModelFoodSource: OnlineFoodSource {
    private let selected: @Sendable () -> (model: RemoteModel, key: String)?
    private let configuration: URLSessionConfiguration
    var log = Log(category: "lookup")

    /// `selected` is read at each call, and is nil while remote estimation is off or has no key.
    /// `configuration` is replaced in tests.
    public init(
        selected: @escaping @Sendable () -> (model: RemoteModel, key: String)?, configuration: URLSessionConfiguration = .ephemeral
    ) {
        self.selected = selected
        self.configuration = FoodDatabaseRequest.configured(configuration)
    }

    public func foods(named words: [String], place: [String]?) async -> [OnlineFood] {
        guard let (model, key) = selected(), !key.isEmpty else { return [] }
        let request = FoodFigureRequest(food: words.joined(separator: " "), place: place?.joined(separator: " "))
        let client = ProviderClient(provider: model.provider, key: key, configuration: configuration)
        let reply = await client.ask(request, of: model)
        // An answer from a model that was not asked is not this model's (estimation 13.5).
        guard reply.outcome == .answered, model.isNamed(by: reply.reportedModel),
              let body = reply.body,
              let answer = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any],
              let foods = answer["foods"] as? [[String: Any]]
        else {
            if !Task.isCancelled {
                FoodDatabaseRequest.failed("model", reply.outcome == .answered ? "invalid" : reply.outcome.rawValue, log)
            }
            return []
        }
        return foods.compactMap { Self.food($0, tag: model.tag, place: place) }
    }

    /// Nil for a food without a usable carbohydrate figure, with a page and no publisher, or, with a
    /// place, of another publisher.
    private static func food(_ food: [String: Any], tag: String, place: [String]?) -> OnlineFood? {
        let serving = (food["serving_grams"] as? Double).flatMap { $0 > 0 ? $0 : nil }
        let per = food["per"] as? String
        // No more than the weight it is for.
        let most: Double
        switch per {
        case "100 g": most = 100
        case "serving": most = serving ?? .greatestFiniteMagnitude
        default: return nil
        }
        func figure(_ key: String) -> NutrientFigure? {
            FoodDatabaseRequest.grams(food[key], upTo: most).map { per == "100 g" ? .per100Grams($0) : .perServing($0) }
        }
        let publisher = (food["publisher"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name = food["name"] as? String, !name.isEmpty, let carbohydrate = figure("carbohydrate") else { return nil }
        if let place, !FoodDatabaseRequest.text(publisher, holds: place) { return nil }

        let source: FoodSource
        if let page = (food["page"] as? String).flatMap(URL.init(string:)), page.scheme == "https", page.host()?.isEmpty == false {
            guard !publisher.isEmpty else { return nil }
            source = FoodSource(kind: .model, name: "\(publisher), read by \(tag)", page: page)
        } else {
            source = FoodSource(kind: .estimate, name: "Estimate by \(tag)")
        }
        return OnlineFood(
            name: name, source: source, figure: carbohydrate, protein: figure("protein"), fat: figure("fat"), servingGrams: serving
        )
    }
}
