import FoodLookup
import Foundation
import Platform

/// Packets' and foods' figures from USDA FoodData Central, with the user's own key (lookup design, Online).
/// https://fdc.nal.usda.gov/api-guide
public struct FoodDataCentralSource: OnlineFoodSource {
    private let key: @Sendable () -> String?
    private let request: DatabaseRequest

    /// `key` is read at each call; with none no request is made. `configuration` is replaced in tests.
    public init(
        key: @escaping @Sendable () -> String?, configuration: URLSessionConfiguration = .ephemeral, log: Log = Log(category: "lookup")
    ) {
        self.key = key
        request = DatabaseRequest(source: "fooddata_central", configuration: configuration, log: log)
    }

    public func foods(named words: [String], place: [String]?) async -> [OnlineFood] {
        guard let key = key(), !key.isEmpty else { return [] }
        let search = Search(query: (words + (place ?? [])).joined(separator: " "))
        guard let body = try? JSONEncoder().encode(search) else { return [] }
        var post = URLRequest(url: URL(string: "https://api.nal.usda.gov/fdc/v1/foods/search")!.appending(queryItems: [
            URLQueryItem(name: "api_key", value: key),
        ]))
        post.httpMethod = "POST"
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.httpBody = body
        let foods = await request.reply(Reply.self, to: post)?.foods ?? []
        return foods.compactMap { food in
            guard holds(food.description, words) else { return nil }
            if let place, ![food.brandOwner, food.brandName, food.description].contains(where: { holds($0, place) }) { return nil }
            return food.food
        }
    }

    private struct Search: Encodable {
        var query: String
        var dataType = [Food.branded, "Survey (FNDDS)", "SR Legacy"]
        var pageSize = 20
    }

    private struct Reply: Decodable {
        var foods: [Food]
    }

    private struct Food: Decodable {
        static let branded = "Branded"

        struct Nutrient: Decodable {
            var nutrientNumber: String?
            var value: Double?
        }

        var fdcId: Int
        var description: String
        var dataType: String
        var brandOwner: String?
        var brandName: String?
        /// The food's number in the SR Legacy tables, and in the survey's.
        var ndbNumber: Int?
        var foodCode: Int?
        var servingSize: Double?
        var servingSizeUnit: String?
        /// For 100 g, whatever the serving.
        var foodNutrients: [Nutrient]

        private func nutrient(_ number: String) -> Double? {
            foodNutrients.first { $0.nutrientNumber == number }?.value
        }

        var food: OnlineFood? {
            // Carbohydrate is by difference in these sets, with the fibre in it (Q20).
            let fibre = nutrient("291")
            guard let figure = nutrient("205").flatMap({ ($0 - (fibre ?? 0)).per100Grams }), var source else { return nil }
            if fibre != nil { source.name += ", less fibre" }
            return OnlineFood(
                name: description, source: source, figure: figure,
                protein: nutrient("203")?.per100Grams, fat: nutrient("204")?.per100Grams,
                servingGrams: servingSize.flatMap { $0 > 0 && servingSizeUnit == "g" ? $0 : nil }
            )
        }

        /// Nil for a packet with no maker.
        private var source: FoodSource? {
            let page = URL(string: "https://fdc.nal.usda.gov/food-details/\(fdcId)/nutrients")
            guard dataType == Self.branded else {
                return FoodSource(kind: .table, name: "USDA FoodData Central, \(dataType) \(ndbNumber ?? foodCode ?? fdcId)", page: page)
            }
            guard let brandOwner, !brandOwner.isEmpty, brandOwner != "NOT A BRANDED ITEM" else { return nil }
            return FoodSource(kind: .publisher, name: "\(brandOwner), label on USDA FoodData Central", page: page)
        }
    }
}
