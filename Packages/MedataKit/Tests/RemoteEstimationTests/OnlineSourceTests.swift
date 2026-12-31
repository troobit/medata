import Foundation
import FoodLookup
import Platform
import Testing
@testable import RemoteEstimation

/// The two food databases against their recorded replies for `muffin` (lookup design, Online).
struct OnlineSourceTests {
    private static let key = "not a real key"
    private static let version = "1.0"
    /// The headers the system adds to any request.
    private static let system: Set = ["accept", "accept-encoding", "accept-language", "content-length"]

    private static func recorded(_ name: String) throws -> String {
        try String(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")), encoding: .utf8)
    }

    private func openFoodFacts(_ server: StubProtocol.Server, log: Log = Log(category: "lookup")) -> OpenFoodFactsSource {
        OpenFoodFactsSource(version: Self.version, configuration: server.configuration, log: log)
    }

    private func central(_ server: StubProtocol.Server, key: String? = key, log: Log = Log(category: "lookup")) -> FoodDataCentralSource {
        FoodDataCentralSource(key: { key }, configuration: server.configuration, log: log)
    }

    /// Both sources on one server, for what holds of either.
    private func both(_ server: StubProtocol.Server, log: Log = Log(category: "lookup")) -> [any OnlineFoodSource] {
        [openFoodFacts(server, log: log), central(server, log: log)]
    }

    private static func query(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    // MARK: Open Food Facts

    @Test func openFoodFactsIsSentTheWordsAndMedatasVersionAndNothingElse() async throws {
        let server = StubProtocol.Server(status: 200, #"{"hits":[]}"#)
        _ = await openFoodFacts(server).foods(named: ["blueberry", "muffin"], place: ["Marks", "&", "Spencer"])
        #expect(server.requests.count == 1)
        let sent = try #require(server.requests.first)
        #expect(sent.method == "GET" && sent.body.isEmpty)
        #expect(sent.url.absoluteString.hasPrefix("https://search.openfoodfacts.org/search?"))
        #expect(Self.query(sent.url) == [
            "q": "blueberry muffin Marks & Spencer", "page_size": "20",
            "fields": "code,product_name,brands,stores,nutriments,serving_quantity,serving_quantity_unit",
        ])
        #expect(sent.headers["User-Agent"] == "Medata/1.0")
        #expect(Set(sent.headers.keys.map { $0.lowercased() }).isSubset(of: Self.system.union(["user-agent"])))
    }

    /// The mix has no figures, and the bread is no muffin.
    @Test func openFoodFactsGivesEachMuffinWithItsLabel() async throws {
        let foods = await openFoodFacts(.init(status: 200, try Self.recorded("openfoodfacts_search"))).foods(named: ["muffin"], place: nil)
        #expect(foods.map(\.name) == [
            "4 Blueberry Muffins", "Breakfast Muffins", "Smart Jack Protein & Oat Flapjack Blueberry Muffin", "English Muffins",
            "Bluey & Muffin Muffins", "Muffin",
        ])
        #expect(foods[1] == OnlineFood(
            name: "Breakfast Muffins",
            source: FoodSource(
                kind: .publisher, name: "Warburtons, label on Open Food Facts",
                page: URL(string: "https://world.openfoodfacts.org/product/5010044003559")
            ),
            figure: .per100Grams(42.1), protein: .per100Grams(8.7), fat: .per100Grams(2.1), servingGrams: 64
        ))
        // Its label states a unit and no weight.
        #expect(foods[0].servingGrams == nil)
    }

    @Test(arguments: [("Warburtons", ["Breakfast Muffins"]), ("sainsbury's", ["Breakfast Muffins"]), ("Morrisons", ["4 Blueberry Muffins"]), ("Greggs", [])])
    func openFoodFactsAtAPlaceGivesItsBrandsAndItsShopsFoodsAlone(place: String, names: [String]) async throws {
        let foods = await openFoodFacts(.init(status: 200, try Self.recorded("openfoodfacts_search"))).foods(named: ["muffins"], place: [place])
        #expect(foods.map(\.name) == names)
    }

    @Test(arguments: [
        (#""brands":["xx:A"],"nutriments":{"carbohydrates_100g":0,"fat_100g":101}"#, 0.0),
        (#""brands":["xx:A"],"nutriments":{"carbohydrates_100g":100}"#, 100),
        (#""brands":["xx:A"],"nutriments":{"carbohydrates_100g":100.1}"#, nil),
        (#""brands":["xx:A"],"nutriments":{"carbohydrates_100g":-1}"#, nil),
        (#""brands":["xx:A"],"nutriments":{"carbohydrates_100g":"20"}"#, nil),
        (#""brands":["xx:A"],"nutriments":{"proteins_100g":5}"#, nil),
        (#""brands":["xx:A"],"nutriments":null"#, nil),
        (#""brands":["xx:"],"nutriments":{"carbohydrates_100g":20}"#, nil),
        (#""brands":null,"nutriments":{"carbohydrates_100g":20}"#, nil),
        (#""nutriments":{"carbohydrates_100g":20}"#, nil),
    ] as [(String, Double?)])
    func openFoodFactsLeavesOutAProductWithNoMakerOrNoPossibleFigure(fields: String, carbohydrate: Double?) async {
        let server = StubProtocol.Server(status: 200, #"{"hits":[{"code":"1","product_name":"Bun",\#(fields)}]}"#)
        let foods = await openFoodFacts(server).foods(named: ["bun"], place: nil)
        #expect(foods.map(\.figure) == [carbohydrate].compactMap { $0.map(NutrientFigure.per100Grams) })
        #expect(foods.allSatisfy { $0.protein == nil && $0.fat == nil && $0.servingGrams == nil })
    }

    /// A serving of 330 ml is not 330 g.
    @Test func openFoodFactsServingIsOneInGrams() async {
        let server = StubProtocol.Server(status: 200, """
        {"hits":[{"code":"1","product_name":"Cola","brands":["xx:A"],"nutriments":{"carbohydrates_100g":10},
         "serving_quantity":330,"serving_quantity_unit":"ml"}]}
        """)
        #expect(await openFoodFacts(server).foods(named: ["cola"], place: nil).map(\.servingGrams) == [nil])
    }

    // MARK: USDA FoodData Central

    @Test func centralIsSentTheWordsAndTheKeyAndNothingElse() async throws {
        let server = StubProtocol.Server(status: 200, #"{"foods":[]}"#)
        _ = await central(server).foods(named: ["big", "mac"], place: ["McDonald's"])
        #expect(server.requests.count == 1)
        let sent = try #require(server.requests.first)
        #expect(sent.method == "POST")
        #expect(sent.url.absoluteString.hasPrefix("https://api.nal.usda.gov/fdc/v1/foods/search?"))
        #expect(Self.query(sent.url) == ["api_key": Self.key])
        let body = try #require(JSONSerialization.jsonObject(with: sent.body) as? [String: Any])
        #expect(Set(body.keys) == ["query", "dataType", "pageSize"])
        #expect(body["query"] as? String == "big mac McDonald's")
        #expect(body["dataType"] as? [String] == ["Branded", "Survey (FNDDS)", "SR Legacy"])
        #expect(body["pageSize"] as? Int == 20)
        #expect(Set(sent.headers.keys.map { $0.lowercased() }).isSubset(of: Self.system.union(["content-type"])))
    }

    @Test(arguments: [nil, ""])
    func centralIsNotAskedWithoutAKey(key: String?) async {
        let server = StubProtocol.Server(status: 200, #"{"foods":[]}"#)
        #expect(await central(server, key: key).foods(named: ["muffin"], place: nil).isEmpty)
        #expect(server.requests.isEmpty)
    }

    /// The first branded muffin of the reply names no maker.
    @Test func centralGivesEachMuffinLessItsFibre() async throws {
        let foods = await central(.init(status: 200, try Self.recorded("fdc_search"))).foods(named: ["muffin"], place: nil)
        #expect(foods.map(\.source.name) == [
            "FRESH & EASY, label on USDA FoodData Central, less fibre", "USDA FoodData Central, SR Legacy 18274, less fibre",
            "USDA FoodData Central, Survey (FNDDS) 52306550, less fibre", "USDA FoodData Central, Survey (FNDDS) 52302010, less fibre",
        ])
        #expect(foods.map(\.source.kind) == [.publisher, .table, .table, .table])
        #expect(foods.map(\.source.page?.absoluteString) == [475633, 172765, 2707844, 2707830].map {
            "https://fdc.nal.usda.gov/food-details/\($0)/nutrients"
        })
        #expect(foods.map(\.servingGrams) == [170, nil, nil, nil])
        #expect(foods[0].figure == .per100Grams(51.8 - 2.4))
        #expect(foods[0].protein == .per100Grams(5.88))
        #expect(foods[0].fat == .per100Grams(21.8))
        #expect(foods[1].figure == .per100Grams(53.0 - 1.1))
    }

    @Test func centralAtAPlaceGivesItsFoodsAlone() async throws {
        let source = central(.init(status: 200, try Self.recorded("fdc_search")))
        #expect(await source.foods(named: ["muffin"], place: ["Fresh", "&", "Easy"]).map(\.name) == ["MUFFIN"])
        #expect(await source.foods(named: ["muffin"], place: ["Greggs"]).isEmpty)
    }

    @Test(arguments: [
        (#"{"nutrientNumber":"205","value":20}"#, 20.0, "A, label on USDA FoodData Central"),
        (#"{"nutrientNumber":"205","value":20},{"nutrientNumber":"291","value":5}"#, 15, "A, label on USDA FoodData Central, less fibre"),
        (#"{"nutrientNumber":"205","value":0},{"nutrientNumber":"291","value":0}"#, 0, "A, label on USDA FoodData Central, less fibre"),
        (#"{"nutrientNumber":"205","value":5},{"nutrientNumber":"291","value":20}"#, nil, ""),
        (#"{"nutrientNumber":"205","value":140}"#, nil, ""),
        (#"{"nutrientNumber":"205"}"#, nil, ""),
        (#"{"nutrientNumber":"203","value":20}"#, nil, ""),
    ] as [(String, Double?, String)])
    func centralLeavesOutAFoodWithNoPossibleFigure(nutrients: String, carbohydrate: Double?, name: String) async {
        let server = StubProtocol.Server(status: 200, """
        {"foods":[{"fdcId":1,"description":"Bun","dataType":"Branded","brandOwner":"A","servingSize":330,"servingSizeUnit":"ml",
         "foodNutrients":[\(nutrients)]}]}
        """)
        let foods = await central(server).foods(named: ["bun"], place: nil)
        #expect(foods.map(\.figure) == [carbohydrate].compactMap { $0.map(NutrientFigure.per100Grams) })
        #expect(foods.allSatisfy { $0.source.name == name && $0.protein == nil && $0.fat == nil && $0.servingGrams == nil })
    }

    // MARK: Either

    @Test func aFailureGivesNoFoodsAndALineWithNoFoodPlaceOrKey() async {
        let servers: [(StubProtocol.Server, String)] = [
            (.init { _ in nil }, "network_error"), (.init(status: 429, "{}"), "429"), (.init(status: 500, ""), "500"), (.init(status: 200, "<html>"), "invalid"),
        ]
        for (server, code) in servers {
            let lines = Lines()
            for source in both(server, log: Log(category: "lookup") { _, line in lines.add(line) }) {
                #expect(await source.foods(named: ["muffin"], place: ["Greggs"]).isEmpty)
            }
            #expect(server.requests.count == 2)
            #expect(lines.all == ["open_food_facts", "fooddata_central"].map { "event=online_failed source=\($0) code=\(code)" })
        }
    }

    @Test func aRedirectIsNotFollowed() async throws {
        let answer = try Self.recorded("openfoodfacts_search")
        let server = StubProtocol.Server { request in
            request.url.host() == "elsewhere.example" ? (200, [:], Data(answer.utf8)) : (307, ["Location": "https://elsewhere.example/v1"], Data())
        }
        for source in both(server) { #expect(await source.foods(named: ["muffin"], place: nil).isEmpty) }
        #expect(server.requests.map { $0.url.host() } == ["search.openfoodfacts.org", "api.nal.usda.gov"])
    }
}
