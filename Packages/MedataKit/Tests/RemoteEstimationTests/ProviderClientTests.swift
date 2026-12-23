import Estimation
import Foundation
import Platform
import Synchronization
import Testing
@testable import RemoteEstimation

/// `ProviderClient` against a stubbed provider (estimation 12.1, 12.9, 13.5).
struct ProviderClientTests {
    private static let key = "not a real key"
    private static let answer = #"{"foods":[],"added":[]}"#
    private let request = RemoteRequest(
        wordingVersion: "1", instructions: "The instructions.", image: Data([0xFF, 0xD8, 1, 2]), path: .twoView,
        foods: [.init(number: 1, cubicCentimetres: 120)], scaleAtSurface: 0.5
    )

    private func model(_ provider: RemoteProvider) -> RemoteModel {
        let identifier = provider == .anthropic ? "claude-sonnet-5-6" : "gpt-6.2-sol"
        return RemoteModel(id: "one", provider: provider, modelIdentifier: identifier, displayName: "One", tag: "one")
    }

    private func send(_ provider: RemoteProvider, to server: StubProtocol.Server) async -> RemoteReply {
        await ProviderClient(provider: provider, key: Self.key, configuration: server.configuration).send(request, to: model(provider))
    }

    private static func anthropic(stop: String = "end_turn", extra: String = "") -> String {
        """
        {"id":"msg_1","type":"message","role":"assistant","model":"claude-sonnet-5-6","stop_reason":"\(stop)"\(extra),
         "content":[{"type":"thinking","thinking":"","signature":"x"},{"type":"text","text":"{\\"foods\\":[],\\"added\\":[]}"}],
         "usage":{"input_tokens":1800,"output_tokens":240}}
        """
    }

    private static func openAI(status: String = "completed", content: String = #"{"type":"output_text","text":"{\"foods\":[],\"added\":[]}","annotations":[]}"#) -> String {
        """
        {"id":"resp_1","object":"response","model":"gpt-6.2-sol","status":"\(status)",
         "output":[{"type":"reasoning","id":"rs_1","summary":[]},{"type":"message","role":"assistant","content":[\(content)]}],
         "usage":{"input_tokens":1800,"output_tokens":240}}
        """
    }

    // MARK: the request

    @Test func anthropicIsSentTheExactModelTheImageAndTheWords() async throws {
        let server = StubProtocol.Server(status: 200, Self.anthropic())
        let reply = await send(.anthropic, to: server)
        #expect(reply == RemoteReply(outcome: .answered, body: Self.answer, reportedModel: "claude-sonnet-5-6", inputTokens: 1800, outputTokens: 240))
        #expect(server.requests.count == 1)
        let sent = try #require(server.requests.first)
        #expect(sent.url.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(sent.method == "POST")
        #expect(sent.headers["x-api-key"] == Self.key)
        #expect(sent.headers["anthropic-version"] == "2026-10-21")
        let body = try #require(JSONSerialization.jsonObject(with: sent.body) as? [String: Any])
        #expect(Set(body.keys) == ["model", "max_tokens", "system", "messages", "output_config"])
        #expect(body["model"] as? String == "claude-sonnet-5-6")
        #expect(body["system"] as? String == "The instructions.")
        let content = try #require((body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
        #expect((content[0]["source"] as? [String: Any])?["data"] as? String == request.image.base64EncodedString())
        #expect(content[1]["text"] as? String == request.message)
    }

    @Test func openAIIsSentTheExactModelTheImageAndTheWords() async throws {
        let server = StubProtocol.Server(status: 200, Self.openAI())
        let reply = await send(.openai, to: server)
        #expect(reply == RemoteReply(outcome: .answered, body: Self.answer, reportedModel: "gpt-6.2-sol", inputTokens: 1800, outputTokens: 240))
        #expect(server.requests.count == 1)
        let sent = try #require(server.requests.first)
        #expect(sent.url.absoluteString == "https://api.openai.com/v1/responses")
        #expect(sent.headers["Authorization"] == "Bearer \(Self.key)")
        let body = try #require(JSONSerialization.jsonObject(with: sent.body) as? [String: Any])
        #expect(Set(body.keys) == ["model", "store", "max_output_tokens", "reasoning", "input", "text"])
        #expect(body["model"] as? String == "gpt-6.2-sol")
        #expect(body["store"] as? Bool == false)
        let input = try #require(body["input"] as? [[String: Any]])
        #expect(input[0]["content"] as? String == "The instructions.")
        let content = try #require(input[1]["content"] as? [[String: Any]])
        #expect(content[0]["image_url"] as? String == "data:image/jpeg;base64,\(request.image.base64EncodedString())")
        #expect(content[1]["text"] as? String == request.message)
    }

    @Test(arguments: RemoteProvider.allCases)
    func theRequestNamesNoDeviceAndNoUser(provider: RemoteProvider) async throws {
        let server = StubProtocol.Server(status: 500, "")
        _ = await send(provider, to: server)
        let sent = try #require(server.requests.first)
        let own: Set = ["content-type", "content-length", "x-api-key", "anthropic-version", "authorization", "accept", "accept-encoding", "accept-language", "user-agent"]
        #expect(Set(sent.headers.keys.map { $0.lowercased() }).isSubset(of: own))
        let body = String(decoding: sent.body, as: UTF8.self)
        for field in ["user_id", "metadata", "safety_identifier", "\"user\":", "fallback"] { #expect(!body.contains(field)) }
        #expect(!body.contains(Self.key))
    }

    // MARK: the outcomes

    @Test(arguments: [
        (400, "invalid_request_error", nil, RemoteOutcome.refused), (401, "authentication_error", nil, .refused),
        (402, "billing_error", nil, .refused), (403, "permission_error", nil, .refused), (404, "not_found_error", nil, .refused),
        (429, "rate_limit_error", nil, .rateLimited), (429, "rate_limit_error", "enforced_spend_limit_reached", .refused),
        (500, "api_error", nil, .networkError), (529, "overloaded_error", nil, .networkError),
    ] as [(Int, String, String?, RemoteOutcome)])
    func eachOfAnthropicsErrorsHasItsOutcome(status: Int, type: String, code: String?, outcome: RemoteOutcome) async {
        let details = code.map { #", "details": {"error_code": "\#($0)"}"# } ?? ""
        let server = StubProtocol.Server(status: status, #"{"type":"error","error":{"type":"\#(type)","message":"The words."\#(details)}}"#)
        let reply = await send(.anthropic, to: server)
        #expect(reply == RemoteReply(outcome: outcome, reason: outcome == .refused ? "The words." : nil))
        #expect(server.requests.count == 1)
    }

    @Test(arguments: [
        (400, "invalid_request_error", "", RemoteOutcome.refused), (401, "invalid_request_error", "invalid_api_key", .refused),
        (403, "invalid_request_error", "", .refused), (404, "invalid_request_error", "model_not_found", .refused),
        (429, "tokens", "rate_limit_exceeded", .rateLimited), (429, "insufficient_quota", "credit_balance_exhausted", .refused),
        (429, "billing", "project_spend_limit_exceeded", .refused), (500, "server_error", "", .networkError), (503, "server_error", "", .networkError),
    ])
    func eachOfOpenAIsErrorsHasItsOutcome(status: Int, type: String, code: String, outcome: RemoteOutcome) async {
        let server = StubProtocol.Server(status: status, #"{"error":{"message":"The words.","type":"\#(type)","code":"\#(code)","param":null}}"#)
        let reply = await send(.openai, to: server)
        #expect(reply == RemoteReply(outcome: outcome, reason: outcome == .refused ? "The words." : nil))
        #expect(server.requests.count == 1)
    }

    @Test(arguments: RemoteProvider.allCases)
    func aRejectionWithNoWordsGivesItsStatusAndAFailedConnectionIsANetworkError(provider: RemoteProvider) async {
        #expect(await send(provider, to: .init(status: 401, "<html>")) == RemoteReply(outcome: .refused, reason: "HTTP 401"))
        #expect(await send(provider, to: .init { _ in nil }) == RemoteReply(outcome: .networkError))
        #expect(await send(provider, to: .init(status: 200, "<html>")) == RemoteReply(outcome: .invalid))
    }

    /// The key and the photo go to no address but the provider's (12.1).
    @Test(arguments: RemoteProvider.allCases)
    func aRedirectIsNotFollowed(provider: RemoteProvider) async {
        let answer = provider == .anthropic ? Self.anthropic() : Self.openAI()
        let server = StubProtocol.Server { request in
            request.url.host() == "elsewhere.example"
                ? (200, [:], Data(answer.utf8)) : (307, ["Location": "https://elsewhere.example/v1"], Data())
        }
        #expect(await send(provider, to: server) == RemoteReply(outcome: .networkError))
        #expect(server.requests.map { $0.url.host() } == [provider == .anthropic ? "api.anthropic.com" : "api.openai.com"])
    }

    @Test func aModelThatDeclinesIsRefusedAndAnAnswerCutShortIsInvalid() async {
        let declined = await send(.anthropic, to: .init(status: 200, Self.anthropic(stop: "refusal", extra: #","stop_details":{"type":"refusal","explanation":"The words."}"#)))
        #expect(declined.outcome == .refused && declined.reason == "The words.")
        for stop in ["max_tokens", "schema_enforcement_failed"] {
            #expect(await send(.anthropic, to: .init(status: 200, Self.anthropic(stop: stop))).outcome == .invalid)
        }
        let refused = await send(.openai, to: .init(status: 200, Self.openAI(content: #"{"type":"refusal","refusal":"The words."}"#)))
        #expect(refused.outcome == .refused && refused.reason == "The words.")
        #expect(await send(.openai, to: .init(status: 200, Self.openAI(status: "incomplete"))).outcome == .invalid)
    }

    /// The client has no log to write to; what runs it has, and is told only the outcome.
    @Test(arguments: RemoteProvider.allCases)
    func theKeyIsInNoLogLine(provider: RemoteProvider) async throws {
        let lines = Lines()
        let log = Log(category: "Capture") { _, line in lines.add(line) }
        let server = StubProtocol.Server(status: 401, #"{"error":{"message":"Incorrect key \#(Self.key)"}}"#)
        let client = ProviderClient(provider: provider, key: Self.key, configuration: server.configuration)
        let result = await RemoteRunner(client: client, log: log).run(
            try TestCapture.attempt(), settings: RemoteSettings(isOn: true, model: model(provider), hasKey: true, timeout: .seconds(20)),
            database: try TestCapture.database()
        )
        #expect(result?.record.outcome == .refused)
        #expect(!lines.all.isEmpty)
        #expect(lines.all.allSatisfy { !$0.contains(Self.key) })
    }
}

/// The log lines a component wrote.
final class Lines: Sendable {
    private let held = Mutex<[String]>([])

    func add(_ line: String) { held.withLock { $0.append(line) } }
    var all: [String] { held.withLock { $0 } }
}
