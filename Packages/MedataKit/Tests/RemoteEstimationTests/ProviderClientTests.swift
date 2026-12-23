import Estimation
import Foundation
import Testing
@testable import RemoteEstimation

/// Provider clients against a stubbed URL protocol (12.1, 12.9, 13.5; platform 2.4).
@Suite("Provider clients", .serialized)
struct ProviderClientTests {
    /// Not the form of a real key.
    static let key = "test-key-not-a-secret"
    static let answer = #"{"foods":[{"number":1,"name":"Rice","grams":150,"carbohydrate":42}]}"#

    static let models: [RemoteProvider: RemoteModel] = [
        .anthropic: RemoteModel(
            id: "anthropic-sonnet-5-5", provider: .anthropic, modelIdentifier: "claude-sonnet-5-5", displayName: "Claude Sonnet 5.5",
            tag: "sonnet5.5", isDefault: true
        ),
        .openai: RemoteModel(
            id: "openai-gpt-6-3-astra", provider: .openai, modelIdentifier: "gpt-6.3-astra", displayName: "GPT-6.3 Astra",
            tag: "astra6.3", isDefault: false
        ),
    ]

    static func host(_ provider: RemoteProvider) -> String {
        provider == .anthropic ? "api.anthropic.com" : "api.openai.com"
    }

    static let request = RemoteRequest(
        wordingVersion: "1", instructions: "The instructions", image: Data([0xFF, 0xD8, 0xFF, 0xD9]), path: .oneView,
        foods: [NumberedVolume(number: 1, volume: 200)], scaleAtSurface: 0.84
    )

    /// A provider's body for a successful reply from `model` with `text`.
    static func success(_ provider: RemoteProvider, model: String, text: String = answer) -> Data {
        switch provider {
        case .anthropic:
            json([
                "model": model, "stop_reason": "end_turn", "usage": ["input_tokens": 1520, "output_tokens": 210],
                "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": text]],
            ])
        case .openai:
            json([
                "model": model, "status": "completed", "usage": ["input_tokens": 1400, "output_tokens": 180],
                "output": [["type": "reasoning", "summary": []], ["type": "message", "content": [["type": "output_text", "text": text]]]],
            ])
        }
    }

    static func error(_ type: String, _ message: String, code: String? = nil) -> Data {
        var error: [String: Any] = ["type": type, "message": message]
        error["code"] = code
        return json(["type": "error", "error": error])
    }

    /// Sends the request through a client of `provider` whose replies `handler` gives, and returns
    /// the reply, what was sent and the lines logged.
    func send(
        _ provider: RemoteProvider, _ handler: @escaping StubProtocol.Handler
    ) async -> (reply: RemoteReply, sent: [(request: URLRequest, body: Data)], lines: [String]) {
        let host = Self.host(provider)
        StubProtocol.reset(host)
        StubProtocol.handle(host, handler)
        let lines = LogLines()
        let client = ProviderClient(
            provider: provider, key: Self.key, log: lines.log, session: StubProtocol.session(like: ProviderClient.session.configuration)
        )
        let reply = await client.send(Self.request, to: Self.models[provider]!)
        return (reply, StubProtocol.seen(host), lines.all)
    }

    @Test("Anthropic: the identifier verbatim, the key in its header, the photo and the measurements, and nothing else")
    func anthropicRequest() async throws {
        let (reply, sent, _) = await send(.anthropic) { _, _ in (200, Self.success(.anthropic, model: "claude-sonnet-5-5")) }
        #expect(reply == RemoteReply(outcome: .answered, body: Self.answer, reportedModel: "claude-sonnet-5-5", inputTokens: 1520, outputTokens: 210))
        let request = try #require(sent.only)
        #expect(request.request.url?.absoluteString == "https://api.anthropic.com/v1/messages" && request.request.httpMethod == "POST")
        #expect(request.request.value(forHTTPHeaderField: "x-api-key") == Self.key)
        #expect(request.request.value(forHTTPHeaderField: "anthropic-version") == ProviderClient.anthropicVersion)
        let headers = Set((request.request.allHTTPHeaderFields ?? [:]).keys.map { $0.lowercased() })
        #expect(headers.isSubset(of: [
            "content-type", "x-api-key", "anthropic-version", "user-agent", "content-length", "accept", "accept-encoding", "accept-language",
        ]))
        let body = try #require(request.body.object)
        #expect(Set(body.keys) == ["model", "max_tokens", "system", "messages"])
        #expect(body["model"] as? String == "claude-sonnet-5-5")
        #expect(body["system"] as? String == "The instructions")
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.count == 1 && Set(messages[0].keys) == ["role", "content"])
        let content = try #require(messages[0]["content"] as? [[String: Any]])
        let source = try #require(content.first?["source"] as? [String: Any])
        #expect(source["data"] as? String == Self.request.image.base64EncodedString() && source["media_type"] as? String == "image/jpeg")
        #expect(content.last?["text"] as? String == Self.request.measurements)
    }

    @Test("OpenAI: the identifier verbatim, the key as a bearer token, the photo and the measurements, stored nowhere")
    func openAIRequest() async throws {
        let (reply, sent, _) = await send(.openai) { _, _ in (200, Self.success(.openai, model: "gpt-6.3-astra")) }
        #expect(reply == RemoteReply(outcome: .answered, body: Self.answer, reportedModel: "gpt-6.3-astra", inputTokens: 1400, outputTokens: 180))
        let request = try #require(sent.only)
        #expect(request.request.url?.absoluteString == "https://api.openai.com/v1/responses" && request.request.httpMethod == "POST")
        #expect(request.request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.key)")
        let headers = Set((request.request.allHTTPHeaderFields ?? [:]).keys.map { $0.lowercased() })
        #expect(headers.isSubset(of: [
            "content-type", "authorization", "user-agent", "content-length", "accept", "accept-encoding", "accept-language",
        ]))
        let body = try #require(request.body.object)
        #expect(Set(body.keys) == ["model", "max_output_tokens", "instructions", "input", "store"])
        #expect(body["model"] as? String == "gpt-6.3-astra" && body["store"] as? Bool == false)
        let input = try #require(body["input"] as? [[String: Any]])
        let content = try #require(input.first?["content"] as? [[String: Any]])
        #expect(content.first?["image_url"] as? String == "data:image/jpeg;base64,\(Self.request.image.base64EncodedString())")
        #expect(content.last?["text"] as? String == Self.request.measurements)
    }

    @Test("A redirect is not followed, so the key and the photo go to no other address", arguments: [RemoteProvider.anthropic, .openai])
    func redirected(provider: RemoteProvider) async {
        let (other, host) = ("203.0.113.10", Self.host(provider))
        StubProtocol.reset(other)
        StubProtocol.reset(host)
        StubProtocol.handle(host, headers: ["Location": "https://\(other)/"]) { _, _ in (307, Data()) }
        let client = ProviderClient(provider: provider, key: Self.key, log: LogLines().log, session: StubProtocol.session())
        let reply = await client.send(Self.request, to: Self.models[provider]!)
        #expect(StubProtocol.seen(other).isEmpty)
        #expect(reply == RemoteReply(outcome: .networkError))
    }

    @Test("The session keeps no cookies and no cache and names no device")
    func session() {
        let configuration = ProviderClient.session.configuration
        #expect(configuration.httpCookieStorage == nil && configuration.urlCache == nil)
        #expect(configuration.httpAdditionalHeaders?.count == 1 && configuration.httpAdditionalHeaders?["User-Agent"] as? String == "Medata")
        #expect(configuration.timeoutIntervalForRequest > Double(RemoteSettings.timeouts.upperBound))
    }

    @Test("A reply from another model is invalid; OpenAI's dated snapshot of the identifier is the same model", arguments: [
        (RemoteProvider.anthropic, "claude-opus-5-5", RemoteOutcome.invalid), (.anthropic, "claude-sonnet-5", .invalid),
        (.anthropic, "claude-sonnet-5-5-20260401", .invalid), (.openai, "gpt-6.3-astra-2026-09-12", .answered),
        (.openai, "gpt-6.2-sol", .invalid), (.openai, "gpt-6.3-astra-mini", .invalid),
    ])
    func reportedModel(provider: RemoteProvider, reported: String, outcome: RemoteOutcome) async {
        let (reply, _, _) = await send(provider) { _, _ in (200, Self.success(provider, model: reported)) }
        #expect(reply.outcome == outcome && reply.reportedModel == reported)
    }

    @Test("Anthropic's errors map to their outcomes, a rejected key and a failed payment to refused with the provider's words", arguments: [
        (401, "authentication_error", "invalid x-api-key", RemoteOutcome.refused),
        (402, "billing_error", "Your credit balance is too low", .refused),
        (403, "permission_error", "Your API key does not have permission", .refused),
        (400, "invalid_request_error", "Your credit balance is too low to access the API", .refused),
        (404, "not_found_error", "model: claude-sonnet-5-5", .refused),
        (429, "rate_limit_error", "Rate limited", .rateLimited),
        (500, "api_error", "Internal server error", .networkError),
        (529, "overloaded_error", "Overloaded", .networkError),
    ])
    func anthropicErrors(status: Int, type: String, message: String, outcome: RemoteOutcome) async {
        let (reply, _, _) = await send(.anthropic) { _, _ in (status, Self.error(type, message)) }
        #expect(reply.outcome == outcome)
        #expect(reply.reason == (outcome == .refused ? message : nil))
    }

    @Test("OpenAI's errors map to their outcomes; a spent quota is a failed payment", arguments: [
        (401, "invalid_api_key", "Incorrect API key provided", RemoteOutcome.refused),
        (403, "unsupported_country_region_territory", "Country not supported", .refused),
        (429, "insufficient_quota", "You exceeded your current quota", .refused),
        (429, "rate_limit_exceeded", "Rate limit reached", .rateLimited),
        (400, "invalid_value", "Invalid model", .refused),
        (500, "server_error", "The server had an error", .networkError),
        (503, "service_unavailable", "Slow down", .networkError),
    ])
    func openAIErrors(status: Int, code: String, message: String, outcome: RemoteOutcome) async {
        let (reply, _, _) = await send(.openai) { _, _ in (status, Self.error("invalid_request_error", message, code: code)) }
        #expect(reply.outcome == outcome)
        #expect(reply.reason == (outcome == .refused ? message : nil))
    }

    @Test("A model's refusal is refused with its words", arguments: [RemoteProvider.anthropic, .openai])
    func modelRefusal(provider: RemoteProvider) async {
        let body = provider == .anthropic
            ? json(["model": "claude-sonnet-5-5", "stop_reason": "refusal", "stop_details": ["category": "general_harms"], "content": []])
            : json(["model": "gpt-6.3-astra", "output": [["type": "message", "content": [["type": "refusal", "refusal": "I can't help with that."]]]]])
        let (reply, _, _) = await send(provider) { _, _ in (200, body) }
        #expect(reply.outcome == .refused)
        #expect(reply.reason == (provider == .anthropic ? "The model declined to answer (general_harms)." : "I can't help with that."))
    }

    @Test("No network, and a body that is not the provider's form", arguments: [RemoteProvider.anthropic, .openai])
    func failures(provider: RemoteProvider) async {
        let (offline, _, _) = await send(provider) { _, _ in throw URLError(.notConnectedToInternet) }
        #expect(offline.outcome == .networkError)
        let (garbled, _, _) = await send(provider) { _, _ in (200, Data("<html>".utf8)) }
        #expect(garbled.outcome == .invalid)
        let (empty, _, _) = await send(provider) { _, _ in (200, json(["model": Self.models[provider]!.modelIdentifier])) }
        #expect(empty.outcome == .invalid)
    }

    @Test("Each send logs one line, and the key is in none", arguments: [RemoteProvider.anthropic, .openai])
    func keyNeverLogged(provider: RemoteProvider) async {
        var lines: [String] = []
        for status in [200, 401, 429, 500] {
            let body = status == 200 ? Self.success(provider, model: Self.models[provider]!.modelIdentifier) : Self.error("error", Self.key)
            lines += await send(provider) { _, _ in (status, body) }.lines
        }
        lines += await send(provider) { _, _ in throw URLError(.timedOut) }.lines
        #expect(lines.count == 5)
        #expect(lines.allSatisfy { $0.hasPrefix("event=remote.reply") && !$0.contains(Self.key) })
        #expect(lines[1] == "event=remote.reply code=\(provider.rawValue) status=401 outcome=refused")
    }
}

extension Array {
    /// The one element, or nil where there are none or several.
    var only: Element? {
        count == 1 ? first : nil
    }
}
