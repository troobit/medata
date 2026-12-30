import FoodLookup
import Foundation
import Platform
import Testing
@testable import RemoteEstimation

/// `FoodDataCentralSource` against a recorded reply for `muffin` (lookup 2.2, 2.6, 4.1; decision Q20).
struct FoodDataCentralSourceTests {
    private static let key = "not a real key"

    private func source(_ server: StubProtocol.Server, key: String? = Self.key) -> FoodDataCentralSource {
        FoodDataCentralSource(key: { key }, configuration: server.configuration)
    }

    private func foods(_ server: StubProtocol.Server, at place: [String]? = nil) async -> [OnlineFood] {
        await source(server).foods(named: ["muffin"], place: place)
    }

    private static func reply(_ fields: String, carbohydrate: String) -> StubProtocol.Server {
        StubProtocol.Server(status: 200, """
        {"foods":[{"fdcId":1,"dataType":"Branded","brandOwner":"Maker","description":"MUFFIN",\(fields)
        "foodNutrients":[\(carbohydrate)]}]}
        """)
    }

    private static func nutrient(_ number: String, _ value: Double) -> String {
        #"{"nutrientNumber":"\#(number)","value":\#(value)}"#
    }

    @Test(arguments: [nil, ""] as [String?])
    func withNoKeyNoRequestIsMade(key: String?) async throws {
        let server = try StubProtocol.Server(replying: "fdc_search")
        #expect(await source(server, key: key).foods(named: ["muffin"], place: nil).isEmpty)
        #expect(server.requests.isEmpty)
    }

    @Test(arguments: [(nil, "muffin"), (["fresh", "easy"], "muffin fresh easy")] as [([String]?, String)])
    func oneRequestHoldsTheKeyTheWordsAndThePlaceAndNothingElse(place: [String]?, asked: String) async throws {
        let server = try StubProtocol.Server(replying: "fdc_search")
        _ = await foods(server, at: place)
        #expect(server.requests.count == 1)
        let sent = try #require(server.requests.first)
        #expect(sent.method == "POST")
        #expect(Set(sent.headers.keys).subtracting(["Content-Length"]) == ["Content-Type"])
        #expect(sent.headers["Content-Type"] == "application/json")
        let url = try #require(URLComponents(url: sent.url, resolvingAgainstBaseURL: false))
        #expect(url.host == "api.nal.usda.gov" && url.path == "/fdc/v1/foods/search" && url.scheme == "https")
        #expect(url.queryItems == [URLQueryItem(name: "api_key", value: Self.key)])
        let body = try #require(JSONSerialization.jsonObject(with: sent.body) as? [String: Any])
        #expect(Set(body.keys) == ["query", "dataType", "pageSize"])
        #expect(body["query"] as? String == asked)
        #expect(body["dataType"] as? [String] == ["Branded", "Survey (FNDDS)", "SR Legacy"])
        #expect(body["pageSize"] as? Int == 20)
    }

    @Test func carbohydrateIsTakenLessFibreAndABrandedFoodIsItsMakers() async throws {
        let found = await foods(try StubProtocol.Server(replying: "fdc_search"))
        // The first recorded food has no maker: `NOT A BRANDED ITEM`.
        #expect(found.map(\.name) == [
            "MUFFIN", "Muffins, blueberry, commercially prepared (Includes mini-muffins)", "Muffin, zucchini", "Muffin, fruit",
        ])
        let carbohydrate = found.map { food in
            guard case .per100Grams(let value) = food.figure else { return -1.0 }
            return value
        }
        // 51.8 less 2.4, 53 less 1.1, 42.64 less 0.9, 53 less 1.1.
        for (value, expected) in zip(carbohydrate, [49.4, 51.9, 41.74, 51.9]) { #expect(abs(value - expected) < 1e-9) }
        #expect(found[0].source == FoodSource(
            kind: .publisher, name: "FRESH & EASY, label on USDA FoodData Central, less fibre",
            page: URL(string: "https://fdc.nal.usda.gov/food-details/475633/nutrients")
        ))
        #expect(found[0].protein == .per100Grams(5.88))
        #expect(found[0].fat == .per100Grams(21.8))
        #expect(found[0].servingGrams == 170)
        #expect(found[1].source == FoodSource(
            kind: .table, name: "USDA FoodData Central, SR Legacy 18274, less fibre",
            page: URL(string: "https://fdc.nal.usda.gov/food-details/172765/nutrients")
        ))
        #expect(found[1].servingGrams == nil)
        #expect(found[2].source.name == "USDA FoodData Central, Survey (FNDDS) 52306550, less fibre")
    }

    @Test func aFoodWithNoFibreFigureKeepsItsCarbohydrateAndItsNameSaysNothingOfFibre() async throws {
        let food = try #require(await foods(Self.reply(#""servingSize":30,"servingSizeUnit":"ml","#, carbohydrate: Self.nutrient("205", 40))).first)
        #expect(food.figure == .per100Grams(40))
        #expect(food.source.name == "Maker, label on USDA FoodData Central")
        #expect(food.protein == nil && food.fat == nil && food.servingGrams == nil)
    }

    /// No carbohydrate, more than 100 g in 100 g, or more fibre than carbohydrate.
    @Test(arguments: [[("203", 4.0)], [("205", 100.5)], [("205", 2.0), ("291", 2.5)]])
    func aFoodWithoutAUsableFigureIsLeftOut(nutrients: [(String, Double)]) async {
        let server = Self.reply("", carbohydrate: nutrients.map { Self.nutrient($0.0, $0.1) }.joined(separator: ","))
        #expect(await foods(server).isEmpty)
    }

    @Test func withAPlaceOnlyFoodsOfItsWordsAreKept() async throws {
        let server = try StubProtocol.Server(replying: "fdc_search")
        #expect(await foods(server, at: ["fresh", "easy"]).map(\.source.kind) == [.publisher])
        #expect(await foods(server, at: ["zucchini"]).map(\.name) == ["Muffin, zucchini"])
        #expect(await foods(server, at: ["wetherspoon"]).isEmpty)
    }

    @Test(arguments: [403, 429, 500])
    func aFailureGivesNoFoodsAndTheKeyIsInNoLogLine(status: Int) async {
        let lines = Lines()
        let server = StubProtocol.Server(status: status, #"{"error":{"message":"\#(Self.key)"}}"#)
        var source = source(server)
        source.log = Log(category: "lookup") { _, line in lines.add(line) }
        #expect(await source.foods(named: ["muffin"], place: nil).isEmpty)
        #expect(server.requests.count == 1)
        #expect(lines.all == ["event=online_failed source=fooddatacentral code=\(status)"])
    }

    @Test func aRedirectIsNotFollowed() async throws {
        let redirecting = StubProtocol.Server { request in
            request.url.host() == "elsewhere.example" ? (200, [:], Data()) : (307, ["Location": "https://elsewhere.example/"], Data())
        }
        #expect(await foods(redirecting).isEmpty)
        #expect(redirecting.requests.map { $0.url.host() } == ["api.nal.usda.gov"])
    }
}
