import Estimation
import FoodLookup
import Foundation
import Platform
import Testing
@testable import RemoteEstimation

/// `FoodFigureRequest`, `ProviderClient.ask` and `ModelFoodSource` against replies written in each
/// provider's documented form (lookup 2.2, 3.3, 4.1). No request leaves the test.
struct ModelFoodSourceTests {
    private static let key = "not a real key"

    private static func model(_ provider: RemoteProvider) -> RemoteModel {
        provider == .anthropic
            ? RemoteModel(id: "a", provider: .anthropic, modelIdentifier: "claude-sonnet-5-6", displayName: "A", tag: "sonnet5.6")
            : RemoteModel(id: "o", provider: .openai, modelIdentifier: "gpt-6.2-sol", displayName: "O", tag: "gpt6.2-sol")
    }

    private static func reply(_ provider: RemoteProvider) throws -> StubProtocol.Server {
        try StubProtocol.Server(replying: provider == .anthropic ? "anthropic_food_reply" : "openai_food_reply")
    }

    /// An Anthropic reply whose answer holds these foods.
    private static func answering(_ foods: String..., model: String = "claude-sonnet-5-6", stop: String = "end_turn") -> StubProtocol.Server {
        let text = #"{"foods":[\#(foods.joined(separator: ","))]}"#
        let message: [String: Any] = ["model": model, "stop_reason": stop, "content": [["type": "text", "text": text]]]
        let body = try! JSONSerialization.data(withJSONObject: message)
        return StubProtocol.Server { _ in (200, [:], body) }
    }

    private static func food(
        publisher: String = "Maker", page: String = #""https://maker.example/muffin""#, carbohydrate: String = "30",
        per: String = "100 g", grams: String = "null"
    ) -> String {
        #"{"name":"Muffin","publisher":"\#(publisher)","page":\#(page),"carbohydrate":\#(carbohydrate),"protein":null,"fat":null,"per":"\#(per)","serving_grams":\#(grams)}"#
    }

    private func foods(
        _ server: StubProtocol.Server, _ provider: RemoteProvider = .anthropic, at place: [String]? = nil, lines: Lines = Lines()
    ) async -> [OnlineFood] {
        var source = ModelFoodSource(selected: { (Self.model(provider), Self.key) }, configuration: server.configuration)
        source.log = Log(category: "lookup") { _, line in lines.add(line) }
        return await source.foods(named: ["steak", "mash"], place: place)
    }

    // MARK: the request

    @Test(arguments: RemoteProvider.allCases, [nil, "wetherspoon"])
    func theBodyHoldsTheFoodThePlaceTheSchemaAndWebSearchAndNoImage(provider: RemoteProvider, place: String?) async throws {
        let server = try Self.reply(provider)
        _ = await foods(server, provider, at: place.map { [$0] })
        #expect(server.requests.count == 1)
        let sent = try #require(server.requests.first)
        let body = try #require(JSONSerialization.jsonObject(with: sent.body) as? [String: Any])
        let request = FoodFigureRequest(food: "steak mash", place: place)
        #expect(body["model"] as? String == Self.model(provider).modelIdentifier)
        let schema = try JSONSerialization.jsonObject(with: Data(FoodFigureRequest.schema.utf8)) as? NSDictionary
        let tools = try #require(body["tools"] as? [[String: Any]])
        switch provider {
        case .anthropic:
            #expect(sent.url.absoluteString == "https://api.anthropic.com/v1/messages")
            #expect(sent.headers["x-api-key"] == Self.key)
            #expect(sent.headers["anthropic-version"] == "2026-10-21")
            #expect(Set(body.keys) == ["model", "max_tokens", "system", "messages", "output_config", "tools"])
            #expect(body["system"] as? String == request.instructions)
            let message = try #require((body["messages"] as? [[String: Any]])?.first)
            #expect(message["content"] as? String == request.message)
            #expect(tools as NSArray == [["type": "web_search_20260318", "name": "web_search", "max_uses": 2]] as NSArray)
            let format = (body["output_config"] as? [String: Any])?["format"] as? [String: Any]
            #expect(format?["schema"] as? NSDictionary == schema)
        case .openai:
            #expect(sent.url.absoluteString == "https://api.openai.com/v1/responses")
            #expect(sent.headers["Authorization"] == "Bearer \(Self.key)")
            #expect(Set(body.keys) == ["model", "store", "max_output_tokens", "reasoning", "input", "text", "tools"])
            #expect(body["store"] as? Bool == false)
            let input = try #require(body["input"] as? [[String: Any]])
            #expect(input.map { $0["content"] as? String } == [request.instructions, request.message])
            #expect(tools as NSArray == [["type": "web_search"]] as NSArray)
            let format = (body["text"] as? [String: Any])?["format"] as? [String: Any]
            #expect(format?["schema"] as? NSDictionary == schema)
        }
        let text = String(decoding: sent.body, as: UTF8.self)
        #expect(!text.contains("image") && !text.contains(Self.key))
    }

    @Test func theMessageNamesTheFoodAndThePlaceAndNothingElse() {
        #expect(FoodFigureRequest(food: "steak mash", place: "wetherspoon").message == "Food: steak mash\nPlace: wetherspoon")
        #expect(FoodFigureRequest(food: "steak mash", place: nil).message == "Food: steak mash")
    }

    @Test(arguments: [false, true])
    func withRemoteEstimationOffOrNoKeyNoRequestIsMade(hasEmptyKey: Bool) async throws {
        let server = try Self.reply(.anthropic)
        let source = ModelFoodSource(
            selected: { hasEmptyKey ? (Self.model(.anthropic), "") : nil }, configuration: server.configuration
        )
        #expect(await source.foods(named: ["muffin"], place: nil).isEmpty)
        #expect(server.requests.isEmpty)
    }

    // MARK: the answer

    @Test(arguments: RemoteProvider.allCases)
    func aFoodWithAPageIsTheModelsReadingAndOneWithoutIsItsEstimate(provider: RemoteProvider) async throws {
        let tag = Self.model(provider).tag
        let found = await foods(try Self.reply(provider), provider)
        #expect(found == [
            OnlineFood(
                name: "8oz sirloin steak with mash",
                source: FoodSource(
                    kind: .model, name: "Wetherspoon, read by \(tag)", page: URL(string: "https://www.jdwetherspoon.com/menus/steak")
                ),
                figure: .perServing(62), protein: .perServing(51), fat: .perServing(34), servingGrams: nil
            ),
            OnlineFood(
                name: "Steak and mashed potato", source: FoodSource(kind: .estimate, name: "Estimate by \(tag)"),
                figure: .per100Grams(12.5), servingGrams: 400
            ),
        ])
    }

    @Test(arguments: [#""http://maker.example/""#, #""the menu""#, #""""#, "null", #""https://""#])
    func anAddressThatIsNotHTTPSMakesAnEstimate(page: String) async {
        let found = await foods(Self.answering(Self.food(page: page)))
        #expect(found.map(\.source) == [FoodSource(kind: .estimate, name: "Estimate by sonnet5.6")])
    }

    /// Missing, negative, above 100 per 100 g or above the serving's own weight, a unit that is not
    /// one of the two, and a page with no publisher.
    @Test(arguments: [
        food(carbohydrate: "null"), food(carbohydrate: "-1"), food(carbohydrate: "101"), food(carbohydrate: #""30""#),
        food(carbohydrate: "90", per: "serving", grams: "80"), food(per: "packet"), food(publisher: " "),
    ])
    func aFoodWithoutAUsableFigureOrPublisherIsLeftOut(food: String) async {
        #expect(await foods(Self.answering(food)).isEmpty)
    }

    @Test func withAPlaceAnotherPublishersFoodIsLeftOut() async {
        let server = Self.answering(Self.food(publisher: "Wetherspoon"), Self.food(publisher: "Another"))
        #expect(await foods(server, at: ["wetherspoon"]).map(\.source.name) == ["Wetherspoon, read by sonnet5.6"])
    }

    @Test(arguments: [
        (200, #"{"model":"claude-sonnet-5-6","stop_reason":"refusal","content":[]}"#, "refused"),
        (200, #"{"model":"claude-sonnet-5-6","stop_reason":"pause_turn","content":[]}"#, "invalid"),
        (200, #"{"model":"claude-sonnet-5-6","stop_reason":"end_turn","content":[{"type":"text","text":"About 30 g."}]}"#, "invalid"),
        (429, #"{"error":{"message":"Slow down"}}"#, "rate_limited"),
        (500, "", "network_error"),
    ])
    func aReplyThatIsNoAnswerGivesNoFoods(status: Int, body: String, code: String) async {
        let lines = Lines()
        #expect(await foods(StubProtocol.Server(status: status, body), lines: lines).isEmpty)
        #expect(lines.all == ["event=online_failed source=model code=\(code)"])
    }

    @Test func aReplyFromAnotherModelGivesNoFoods() async {
        #expect(await foods(Self.answering(Self.food(), model: "claude-haiku-5-5")).isEmpty)
        #expect(await foods(Self.answering(Self.food(), model: "claude-sonnet-5-6-2026-12-01")).count == 1)
    }
}
