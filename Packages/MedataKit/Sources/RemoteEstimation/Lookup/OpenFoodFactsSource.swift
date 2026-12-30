import FoodLookup
import Foundation
import Platform

/// Packets' figures from Open Food Facts, through its search service (lookup design, Online). It is
/// sent the food's words, the place's and the app's version, and nothing else (4.1).
public struct OpenFoodFactsSource: OnlineFoodSource {
    private let version: String
    private let configuration: URLSessionConfiguration
    var log = Log(category: "lookup")

    /// `configuration` is replaced in tests.
    public init(version: String, configuration: URLSessionConfiguration = .ephemeral) {
        self.version = version
        self.configuration = FoodDatabaseRequest.configured(configuration)
    }

    public func foods(named words: [String], place: [String]?) async -> [OnlineFood] {
        var address = URLComponents(string: "https://search.openfoodfacts.org/search")!
        address.queryItems = [
            URLQueryItem(name: "q", value: (words + (place ?? [])).joined(separator: " ")),
            URLQueryItem(name: "page_size", value: "20"),
            URLQueryItem(name: "fields", value: "code,product_name,brands,stores,nutriments,serving_quantity,serving_quantity_unit"),
        ]
        var request = URLRequest(url: address.url!)
        request.setValue("Medata/\(version)", forHTTPHeaderField: "User-Agent")
        let reply = await FoodDatabaseRequest.object(request, from: "openfoodfacts", configuration: configuration, log: log)
        let hits = reply?["hits"] as? [[String: Any]] ?? []
        return hits.compactMap { Self.food($0, words: words, place: place) }
    }

    /// Nil for a product that is not named by the words, has no brand or carbohydrate figure, or,
    /// with a place, is of another brand and shop.
    private static func food(_ product: [String: Any], words: [String], place: [String]?) -> OnlineFood? {
        // A brand is written as `xx:Warburtons`.
        let brands = (product["brands"] as? [String] ?? [])
            .map { $0.replacing(/^[a-z]{2}:/, with: "").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let nutriments = product["nutriments"] as? [String: Any] ?? [:]
        guard let name = product["product_name"] as? String, FoodDatabaseRequest.text(name, holds: words),
              let brand = brands.first,
              let carbohydrate = FoodDatabaseRequest.grams(nutriments["carbohydrates_100g"]),
              let code = product["code"] as? String, !code.isEmpty, code.allSatisfy(\.isNumber)
        else { return nil }
        if let place {
            let sellers = brands + (product["stores"] as? [String] ?? [])
            guard sellers.contains(where: { FoodDatabaseRequest.text($0, holds: place) }) else { return nil }
        }
        func figure(_ key: String) -> NutrientFigure? {
            FoodDatabaseRequest.grams(nutriments[key]).map(NutrientFigure.per100Grams)
        }
        let serving = product["serving_quantity_unit"] as? String == "g" ? product["serving_quantity"] as? Double : nil
        return OnlineFood(
            name: name,
            source: FoodSource(
                kind: .publisher, name: "\(brand), label on Open Food Facts",
                page: URL(string: "https://world.openfoodfacts.org/product/\(code)")
            ),
            figure: .per100Grams(carbohydrate), protein: figure("proteins_100g"), fat: figure("fat_100g"),
            servingGrams: serving.flatMap { $0 > 0 ? $0 : nil }
        )
    }
}
