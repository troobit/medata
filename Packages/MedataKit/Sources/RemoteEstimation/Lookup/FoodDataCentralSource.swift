import FoodLookup
import Foundation
import Platform

/// USDA FoodData Central's search, with the user's own key (lookup design, Online). It is sent the
/// food's words, the place's and the key, and nothing else (4.1). With no key no request is made.
public struct FoodDataCentralSource: OnlineFoodSource {
    private let key: @Sendable () -> String?
    private let configuration: URLSessionConfiguration
    var log = Log(category: "lookup")

    /// `key` is read at each call. `configuration` is replaced in tests.
    public init(key: @escaping @Sendable () -> String?, configuration: URLSessionConfiguration = .ephemeral) {
        self.key = key
        self.configuration = FoodDatabaseRequest.configured(configuration)
    }

    public func foods(named words: [String], place: [String]?) async -> [OnlineFood] {
        guard let key = key(), !key.isEmpty else { return [] }
        var address = URLComponents(string: "https://api.nal.usda.gov/fdc/v1/foods/search")!
        address.queryItems = [URLQueryItem(name: "api_key", value: key)]
        let search: [String: Any] = [
            "query": (words + (place ?? [])).joined(separator: " "),
            "dataType": ["Branded", "Survey (FNDDS)", "SR Legacy"],
            "pageSize": 20,
        ]
        var request = URLRequest(url: address.url!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Strings and a number always encode.
        request.httpBody = try? JSONSerialization.data(withJSONObject: search, options: [.sortedKeys])
        let reply = await FoodDatabaseRequest.object(request, from: "fooddatacentral", configuration: configuration, log: log)
        let foods = reply?["foods"] as? [[String: Any]] ?? []
        return foods.compactMap { Self.food($0, words: words, place: place) }
    }

    /// Nil for a food that is not named by the words, has no carbohydrate figure, is a packet's with
    /// no maker, or, with a place, is not the place's.
    private static func food(_ food: [String: Any], words: [String], place: [String]?) -> OnlineFood? {
        var nutrients: [String: Double] = [:]
        for nutrient in food["foodNutrients"] as? [[String: Any]] ?? [] {
            if let number = nutrient["nutrientNumber"] as? String, let value = nutrient["value"] as? Double {
                nutrients[number] = value
            }
        }
        guard let description = food["description"] as? String, FoodDatabaseRequest.text(description, holds: words),
              let type = food["dataType"] as? String, let id = food["fdcId"] as? Int,
              let total = nutrients["205"]
        else { return nil }
        if let place {
            let fields = ["brandOwner", "brandName", "description"].compactMap { food[$0] as? String }
            guard fields.contains(where: { FoodDatabaseRequest.text($0, holds: place) }) else { return nil }
        }
        // These sets count fibre as carbohydrate, which a label here does not (decision Q20).
        let fibre = nutrients["291"]
        guard let carbohydrate = FoodDatabaseRequest.grams(total - (fibre ?? 0)) else { return nil }

        let kind: FoodSource.Kind
        var name: String
        if type == "Branded" {
            // What the service writes where a packet's food has no maker.
            guard let owner = food["brandOwner"] as? String, !owner.isEmpty, owner != "NOT A BRANDED ITEM" else { return nil }
            (kind, name) = (.publisher, "\(owner), label on USDA FoodData Central")
        } else {
            // The number the table itself cites the food by.
            let number = food["ndbNumber"] as? Int ?? food["foodCode"] as? Int ?? id
            (kind, name) = (.table, "USDA FoodData Central, \(type) \(number)")
        }
        if fibre != nil { name += ", less fibre" }

        func figure(_ number: String) -> NutrientFigure? {
            FoodDatabaseRequest.grams(nutrients[number]).map(NutrientFigure.per100Grams)
        }
        let serving = food["servingSizeUnit"] as? String == "g" ? food["servingSize"] as? Double : nil
        return OnlineFood(
            name: description,
            source: FoodSource(kind: kind, name: name, page: URL(string: "https://fdc.nal.usda.gov/food-details/\(id)/nutrients")),
            figure: .per100Grams(carbohydrate), protein: figure("203"), fat: figure("204"),
            servingGrams: serving.flatMap { $0 > 0 ? $0 : nil }
        )
    }
}
