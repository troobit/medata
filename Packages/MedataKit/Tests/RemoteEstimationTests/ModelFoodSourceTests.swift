import Estimation
import Foundation
import FoodLookup
import Platform
import Testing
@testable import RemoteEstimation

/// The remote model as a source of the food lookup, against replies in the form each provider documents (lookup design, Online).
struct ModelFoodSourceTests {
    private static let key = "not a real key"
    private static let steak = FoodFigureRequest(food: "steak and mash", place: "Wetherspoon")

    private static func model(_ provider: RemoteProvider) -> RemoteModel {
        provider == .anthropic
            ? RemoteModel(id: "one", provider: provider, modelIdentifier: "claude-sonnet-5-6", displayName: "One", tag: "sonnet5.6")
            : RemoteModel(id: "two", provider: provider, modelIdentifier: "gpt-6.2-sol", displayName: "Two", tag: "gpt6.2-sol")
    }

    private static func documented(_ provider: RemoteProvider) throws -> String {
        let name = provider == .anthropic ? "anthropic_food_reply" : "openai_food_reply"
        return try String(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")), encoding: .utf8)
    }

    /// Anthropic's reply with `text` as the model's answer.
    private static func reply(_ text: String, model: String = "claude-sonnet-5-6", stop: String = "end_turn") throws -> String {
        let body: [String: Any] = ["model": model, "stop_reason": stop, "content": [["type": "text", "text": text]]]
        return String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    }

    private static func answer(
        publisher: String = "A", page: String = #""https://a.example/menu""#, carbohydrate: String = "30", per: String = "100 g", serving: String = "null"
    ) -> String {
        """
        {"foods":[{"name":"Bun","publisher":"\(publisher)","page":\(page),"carbohydrate":\(carbohydrate),"protein":8,"fat":null,
         "per":"\(per)","serving_grams":\(serving)}]}
        """
    }

    private static func source(_ server: StubProtocol.Server, _ provider: RemoteProvider = .anthropic, log: Log = Log(category: "lookup")) -> ModelFoodSource {
        ModelFoodSource(selected: { (model(provider), key) }, configuration: server.configuration, log: log)
    }

    private static func foods(_ answer: String, place: [String]? = nil) async throws -> [OnlineFood] {
        await source(.init(status: 200, try reply(answer))).foods(named: ["bun"], place: place)
    }

    // MARK: The request

    @Test func anthropicIsAskedInWordsWithItsWebSearch() async throws {
        let server = StubProtocol.Server(status: 500, "")
        _ = await ProviderClient(provider: .anthropic, key: Self.key, configuration: server.configuration).ask(Self.steak, of: Self.model(.anthropic))
        #expect(server.requests.count == 1)
        let sent = try #require(server.requests.first)
        #expect(sent.url.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(sent.headers["x-api-key"] == Self.key)
        #expect(sent.headers["anthropic-version"] == "2026-10-21")
        let body = try #require(JSONSerialization.jsonObject(with: sent.body) as? NSDictionary)
        #expect(body == [
            "model": "claude-sonnet-5-6", "max_tokens": 16000, "system": Self.steak.instructions,
            "messages": [["role": "user", "content": "Food: steak and mash\nPlace: Wetherspoon"]],
            "tools": [["type": "web_search_20260318", "name": "web_search", "max_uses": 2]],
            "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": try Self.schema()]],
        ] as NSDictionary)
    }

    @Test func openAIIsAskedInWordsWithItsWebSearch() async throws {
        let server = StubProtocol.Server(status: 500, "")
        _ = await ProviderClient(provider: .openai, key: Self.key, configuration: server.configuration).ask(Self.steak, of: Self.model(.openai))
        let sent = try #require(server.requests.first)
        #expect(sent.url.absoluteString == "https://api.openai.com/v1/responses")
        #expect(sent.headers["Authorization"] == "Bearer \(Self.key)")
        let body = try #require(JSONSerialization.jsonObject(with: sent.body) as? NSDictionary)
        #expect(body == [
            "model": "gpt-6.2-sol", "store": false, "max_output_tokens": 16000, "max_tool_calls": 2, "reasoning": ["effort": "low"],
            "tools": [["type": "web_search"]],
            "input": [
                ["role": "system", "content": Self.steak.instructions], ["role": "user", "content": "Food: steak and mash\nPlace: Wetherspoon"],
            ],
            "text": ["format": ["type": "json_schema", "name": "foods", "strict": true, "schema": try Self.schema()]],
        ] as NSDictionary)
    }

    private static func schema() throws -> Any {
        try JSONSerialization.jsonObject(with: Data(FoodFigureRequest.schema.utf8))
    }

    @Test func aFoodWithNoPlaceIsAskedAlone() {
        #expect(FoodFigureRequest(food: "bun").message == "Food: bun")
    }

    // MARK: The answer

    @Test(arguments: RemoteProvider.allCases)
    func aFigureWithItsPageNamesThePublisherAndTheModel(provider: RemoteProvider) async throws {
        let server = StubProtocol.Server(status: 200, try Self.documented(provider))
        let foods = await Self.source(server, provider).foods(named: ["steak", "and", "mash"], place: ["Wetherspoons"])
        #expect(foods == [OnlineFood(
            name: "Steak & Mash",
            source: FoodSource(
                kind: .model, name: "J D Wetherspoon, read by \(Self.model(provider).tag)",
                page: URL(string: "https://www.jdwetherspoon.com/nutrition/steak-and-mash")
            ),
            figure: .perServing(54.2), protein: .perServing(41), fat: .perServing(32.5)
        )])
    }

    /// An answer that names no page anyone can open is the model's own estimate, whatever publisher it names (2.2).
    @Test(arguments: ["null", #""""#, #""the menu""#, #""http://a.example/menu""#, #""https://""#])
    func aFigureWithNoPageIsAnEstimate(page: String) async throws {
        let foods = try await Self.foods(Self.answer(page: page))
        #expect(foods.map(\.source) == [FoodSource(kind: .estimate, name: "Estimate by sonnet5.6")])
        #expect(foods.map(\.figure) == [.per100Grams(30)])
    }

    @Test func atAPlaceAnotherPublishersFigureIsLeftOutAndAnEstimateIsKept() async throws {
        #expect(try await Self.foods(Self.answer(publisher: "Greggs plc"), place: ["Greggs"]).count == 1)
        #expect(try await Self.foods(Self.answer(publisher: "Costa"), place: ["Greggs"]).isEmpty)
        #expect(try await Self.foods(Self.answer(publisher: "", page: "null"), place: ["Greggs"]).map(\.source.kind) == [.estimate])
    }

    @Test func aPageWithNoPublisherIsLeftOut() async throws {
        #expect(try await Self.foods(Self.answer(publisher: " ")).isEmpty)
    }

    /// A figure for a serving is never taken as one for 100 g, nor the other way.
    @Test(arguments: [
        ("100", "100 g", "null", .per100Grams(100), nil), ("100.1", "100 g", "null", nil, nil), ("0", "100 g", "57", .per100Grams(0), 57),
        ("120", "serving", "null", .perServing(120), nil), ("120", "serving", "400", .perServing(120), 400), ("120", "serving", "110", nil, nil),
        ("120", "serving", "0", .perServing(120), nil), ("-1", "serving", "null", nil, nil), ("-1", "100 g", "null", nil, nil), ("null", "100 g", "null", nil, nil),
    ] as [(String, String, String, NutrientFigure?, Double?)])
    func aFigureKeepsWhatItIsForAndAnImpossibleOneIsLeftOut(
        carbohydrate: String, per: String, serving: String, figure: NutrientFigure?, grams: Double?
    ) async throws {
        let foods = try await Self.foods(Self.answer(carbohydrate: carbohydrate, per: per, serving: serving))
        #expect(foods.map(\.figure) == [figure].compactMap { $0 })
        #expect(foods.allSatisfy { $0.servingGrams == grams && $0.fat == nil })
    }

    // MARK: No answer

    @Test func aReplyThatIsNotTheAskedModelsAnswerGivesNoFoods() async throws {
        let refused = #"{"error":{"message":"The words."}}"#
        let replies: [(StubProtocol.Server, String)] = [
            (.init(status: 401, refused), "refused"), (.init(status: 429, refused), "rate_limited"), (.init { _ in nil }, "network_error"),
            (.init(status: 200, try Self.reply(Self.answer(), stop: "refusal")), "refused"),
            (.init(status: 200, try Self.reply(Self.answer(), stop: "pause_turn")), "invalid"),
            (.init(status: 200, try Self.reply(Self.answer(), model: "claude-haiku-5-5")), "invalid"),
            (.init(status: 200, try Self.reply("About 30 g.")), "invalid"),
            (.init(status: 200, try Self.reply(Self.answer(per: "100 kcal"))), "invalid"),
        ]
        for (server, code) in replies {
            let lines = Lines()
            let source = Self.source(server, log: Log(category: "lookup") { _, line in lines.add(line) })
            #expect(await source.foods(named: ["bun"], place: ["A"]).isEmpty)
            #expect(server.requests.count == 1)
            #expect(lines.all == ["event=online_failed source=model code=\(code)"])
        }
    }

    @Test func nothingIsAskedWhileNoModelIsSetUp() async {
        let server = StubProtocol.Server(status: 200, "")
        let source = ModelFoodSource(selected: { nil }, configuration: server.configuration)
        #expect(await source.foods(named: ["bun"], place: nil).isEmpty)
        #expect(server.requests.isEmpty)
    }
}
