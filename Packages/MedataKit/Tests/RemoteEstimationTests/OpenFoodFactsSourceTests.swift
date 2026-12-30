import FoodLookup
import Foundation
import Platform
import Testing
@testable import RemoteEstimation

/// `OpenFoodFactsSource` against a recorded reply for `muffin` (lookup 2.2, 2.6, 4.1).
struct OpenFoodFactsSourceTests {
    private func foods(_ server: StubProtocol.Server, _ words: [String] = ["muffin"], at place: [String]? = nil) async -> [OnlineFood] {
        await OpenFoodFactsSource(version: "1.0", configuration: server.configuration).foods(named: words, place: place)
    }

    /// One product as the service writes it, with fields of the test's own.
    private static func reply(_ fields: String...) -> StubProtocol.Server {
        let hits = fields.enumerated().map { number, fields in #"{"code":"\#(number + 1)",\#(fields)}"# }
        return StubProtocol.Server(status: 200, #"{"hits":[\#(hits.joined(separator: ","))]}"#)
    }

    @Test(arguments: [(nil, "blueberry muffin"), (["tesco"], "blueberry muffin tesco")] as [([String]?, String)])
    func oneRequestHoldsTheWordsThePlaceAndTheUserAgentAndNothingElse(place: [String]?, asked: String) async throws {
        let server = try StubProtocol.Server(replying: "openfoodfacts_search")
        _ = await foods(server, ["blueberry", "muffin"], at: place)
        #expect(server.requests.count == 1)
        let sent = try #require(server.requests.first)
        #expect(sent.method == "GET")
        #expect(sent.body.isEmpty)
        #expect(sent.headers == ["User-Agent": "Medata/1.0"])
        let url = try #require(URLComponents(url: sent.url, resolvingAgainstBaseURL: false))
        #expect(url.host == "search.openfoodfacts.org" && url.path == "/search" && url.scheme == "https")
        #expect(url.queryItems == [
            URLQueryItem(name: "q", value: asked),
            URLQueryItem(name: "page_size", value: "20"),
            URLQueryItem(name: "fields", value: "code,product_name,brands,stores,nutriments,serving_quantity,serving_quantity_unit"),
        ])
    }

    @Test func theRecordedProductsWithABrandAndACarbohydrateFigureAreGivenInTheirOrder() async throws {
        let found = await foods(try StubProtocol.Server(replying: "openfoodfacts_search"))
        // `Muffin Mix` has no figures, and the bread is not named a muffin.
        #expect(found.map(\.name) == [
            "4 Blueberry Muffins", "Breakfast Muffins", "Smart Jack Protein & Oat Flapjack Blueberry Muffin", "English Muffins",
            "Bluey & Muffin Muffins", "Muffin",
        ])
        #expect(found[0] == OnlineFood(
            name: "4 Blueberry Muffins",
            source: FoodSource(
                kind: .publisher, name: "morrisons, label on Open Food Facts",
                page: URL(string: "https://world.openfoodfacts.org/product/5010251558866")
            ),
            figure: .per100Grams(44.8), protein: .per100Grams(4.1), fat: .per100Grams(21.4), servingGrams: nil
        ))
        #expect(found[1].figure == .per100Grams(42.1))
        #expect(found[1].servingGrams == 64)
        #expect(found[1].source.name == "Warburtons, label on Open Food Facts")
    }

    /// The place may be the product's maker or a shop that sells it.
    @Test(arguments: [("morrison", "4 Blueberry Muffins"), ("tesco", "Breakfast Muffins")])
    func withAPlaceOnlyItsBrandAndShopAreKept(word: String, product: String) async throws {
        let server = try StubProtocol.Server(replying: "openfoodfacts_search")
        #expect(await foods(server, at: [word]).map(\.name) == [product])
    }

    @Test func aProductWithNoBrandOrNoUsableCarbohydrateIsLeftOut() async {
        let server = Self.reply(
            #""product_name":"Muffin","nutriments":{"carbohydrates_100g":40}"#,
            #""product_name":"Muffin","brands":["xx:"],"nutriments":{"carbohydrates_100g":40}"#,
            #""product_name":"Muffin","brands":["Maker"]"#,
            #""product_name":"Muffin","brands":["Maker"],"nutriments":{"carbohydrates_100g":"40"}"#,
            #""product_name":"Muffin","brands":["Maker"],"nutriments":{"carbohydrates_100g":100.1}"#,
            #""product_name":"Muffin","brands":["Maker"],"nutriments":{"carbohydrates_100g":-1}"#,
            #""brands":["Maker"],"nutriments":{"carbohydrates_100g":40}"#
        )
        #expect(await foods(server).isEmpty)
    }

    @Test func aProductWithoutProteinFatOrAServingInGramsIsKeptWithoutThem() async throws {
        let server = Self.reply(
            #""product_name":"Muffin","brands":["Maker"],"nutriments":{"carbohydrates_100g":0,"proteins_100g":101},"serving_quantity":330,"serving_quantity_unit":"ml""#
        )
        let food = try #require(await foods(server).first)
        #expect(food.figure == .per100Grams(0))
        #expect(food.protein == nil && food.fat == nil && food.servingGrams == nil)
    }

    @Test(arguments: [(429, ""), (500, "{}"), (200, "<html>"), (200, "{}")])
    func aFailureGivesNoFoodsAndIsTriedOnce(status: Int, body: String) async {
        let server = StubProtocol.Server(status: status, body)
        #expect(await foods(server).isEmpty)
        #expect(server.requests.count == 1)
    }

    @Test func noNetworkGivesNoFoodsAndALineWithACodeAlone() async {
        let lines = Lines()
        var source = OpenFoodFactsSource(version: "1.0", configuration: StubProtocol.Server { _ in nil }.configuration)
        source.log = Log(category: "lookup") { _, line in lines.add(line) }
        #expect(await source.foods(named: ["muffin"], place: ["tesco"]).isEmpty)
        #expect(lines.all == ["event=online_failed source=openfoodfacts code=network"])
    }

    @Test func aRedirectIsNotFollowed() async throws {
        let answer = try fixture("openfoodfacts_search")
        let server = StubProtocol.Server { request in
            request.url.host() == "elsewhere.example" ? (200, [:], answer) : (307, ["Location": "https://elsewhere.example/"], Data())
        }
        #expect(await foods(server).isEmpty)
        #expect(server.requests.map { $0.url.host() } == ["search.openfoodfacts.org"])
    }
}
