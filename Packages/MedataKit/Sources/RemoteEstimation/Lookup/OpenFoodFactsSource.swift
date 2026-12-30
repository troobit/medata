import FoodLookup
import Foundation
import Platform

/// Packets' figures from Open Food Facts' search service (lookup design, Online).
/// https://search.openfoodfacts.org/docs
public struct OpenFoodFactsSource: OnlineFoodSource {
    private let version: String
    private let request: DatabaseRequest

    /// `version` is Medata's, which the service asks an app to name. `configuration` is replaced in tests.
    public init(version: String, configuration: URLSessionConfiguration = .ephemeral, log: Log = Log(category: "lookup")) {
        self.version = version
        request = DatabaseRequest(source: "open_food_facts", configuration: configuration, log: log)
    }

    public func foods(named words: [String], place: [String]?) async -> [OnlineFood] {
        var search = URLComponents(string: "https://search.openfoodfacts.org/search")!
        search.queryItems = [
            URLQueryItem(name: "q", value: (words + (place ?? [])).joined(separator: " ")),
            URLQueryItem(name: "page_size", value: "20"),
            URLQueryItem(name: "fields", value: "code,product_name,brands,stores,nutriments,serving_quantity,serving_quantity_unit"),
        ]
        var get = URLRequest(url: search.url!)
        get.setValue("Medata/\(version)", forHTTPHeaderField: "User-Agent")
        let products = await request.reply(Reply.self, to: get)?.hits ?? []
        return products.compactMap { product in
            guard holds(product.name, words) else { return nil }
            if let place, !(product.brands + product.stores).contains(where: { holds($0, place) }) { return nil }
            return product.food
        }
    }

    private struct Reply: Decodable {
        var hits: [Product]
    }

    /// A field typed in another form than the service's is as one that is absent, and loses only its own product.
    private struct Product: Decodable {
        var code: String?
        var name: String?
        var brands: [String]
        var stores: [String]
        var carbohydrate: Double?
        var protein: Double?
        var fat: Double?
        var serving: Double?
        var servingUnit: String?

        enum CodingKeys: String, CodingKey {
            case code, brands, stores, nutriments
            case name = "product_name"
            case serving = "serving_quantity"
            case servingUnit = "serving_quantity_unit"
        }

        enum Nutriments: String, CodingKey {
            case carbohydrate = "carbohydrates_100g"
            case protein = "proteins_100g"
            case fat = "fat_100g"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            code = try? container.decode(String.self, forKey: .code)
            name = try? container.decode(String.self, forKey: .name)
            // A brand is written with a language before it: `xx:Warburtons`.
            brands = ((try? container.decode([String].self, forKey: .brands)) ?? [])
                .map { $0.replacing(/^[a-z]{2}:/, with: "").trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            stores = (try? container.decode([String].self, forKey: .stores)) ?? []
            serving = try? container.decode(Double.self, forKey: .serving)
            servingUnit = try? container.decode(String.self, forKey: .servingUnit)
            let nutriments = try? container.nestedContainer(keyedBy: Nutriments.self, forKey: .nutriments)
            carbohydrate = try? nutriments?.decode(Double.self, forKey: .carbohydrate)
            protein = try? nutriments?.decode(Double.self, forKey: .protein)
            fat = try? nutriments?.decode(Double.self, forKey: .fat)
        }

        var food: OnlineFood? {
            guard let name, let brand = brands.first, let figure = carbohydrate?.per100Grams,
                  let code, let page = URL(string: "https://world.openfoodfacts.org/product/\(code)") else { return nil }
            return OnlineFood(
                name: name, source: FoodSource(kind: .publisher, name: "\(brand), label on Open Food Facts", page: page),
                figure: figure, protein: protein?.per100Grams, fat: fat?.per100Grams,
                servingGrams: serving.flatMap { $0 > 0 && servingUnit == "g" ? $0 : nil }
            )
        }
    }
}
