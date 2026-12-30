import Estimation
import Foundation

/// OpenAI's Responses API. https://platform.openai.com/docs/api-reference/responses
struct OpenAIFormat: ProviderFormat {
    let key: String
    let endpoint = URL(string: "https://api.openai.com/v1/responses")!

    var headers: [String: String] {
        ["Authorization": "Bearer \(key)"]
    }

    func body(_ request: RemoteRequest, model: String) throws -> [String: Any] {
        [
            "model": model,
            "store": false,
            "max_output_tokens": 16000,
            "reasoning": ["effort": "low"],
            "input": [
                ["role": "system", "content": request.instructions],
                ["role": "user", "content": [
                    ["type": "input_image", "image_url": "data:image/jpeg;base64,\(request.image.base64EncodedString())"],
                    ["type": "input_text", "text": request.message],
                ]],
            ],
            "text": ["format": ["type": "json_schema", "name": "meal", "strict": true, "schema": try Self.schema(RemoteAnswer.schema)]],
        ]
    }

    /// https://developers.openai.com/api/docs/guides/tools-web-search
    func body(_ request: FoodFigureRequest, model: String) throws -> [String: Any] {
        [
            "model": model,
            "store": false,
            "max_output_tokens": 16000,
            "max_tool_calls": 2,
            "reasoning": ["effort": "low"],
            "tools": [["type": "web_search"]],
            "input": [["role": "system", "content": request.instructions], ["role": "user", "content": request.message]],
            "text": ["format": ["type": "json_schema", "name": "foods", "strict": true, "schema": try Self.schema(FoodFigureRequest.schema)]],
        ]
    }

    private struct Response: Decodable {
        struct Item: Decodable {
            struct Part: Decodable {
                var type: String
                var text: String?
                var refusal: String?
            }

            var type: String
            var content: [Part]?
        }

        struct Usage: Decodable {
            var input_tokens: Int?
            var output_tokens: Int?
        }

        var model: String
        var status: String?
        var output: [Item]
        var usage: Usage?
    }

    func reply(_ data: Data) -> RemoteReply {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return RemoteReply(outcome: .invalid) }
        // Reasoning and web search items may come before the message.
        let parts = response.output.last { $0.type == "message" }?.content ?? []
        var reply = RemoteReply(
            outcome: .answered, body: parts.last { $0.type == "output_text" }?.text, reportedModel: response.model,
            inputTokens: response.usage?.input_tokens, outputTokens: response.usage?.output_tokens
        )
        if let refusal = parts.first(where: { $0.type == "refusal" })?.refusal {
            reply.outcome = .refused
            reply.reason = refusal
        } else if response.status != "completed" {
            reply.outcome = .invalid
        }
        return reply
    }

    private struct Failure: Decodable {
        struct Problem: Decodable {
            var message: String?
            var type: String?
            var code: String?
        }

        var error: Problem
    }

    /// The codes of a 429 that waiting does not clear.
    private static let paymentCodes: Set<String> = [
        "insufficient_quota", "credit_balance_exhausted", "organization_spend_limit_exceeded", "project_spend_limit_exceeded",
        "api_key_spend_limit_exceeded", "organization_usage_limit_exceeded",
    ]

    func failure(_ data: Data) -> ProviderFailure {
        let problem = (try? JSONDecoder().decode(Failure.self, from: data))?.error
        let codes = [problem?.type, problem?.code].compactMap { $0 }
        return ProviderFailure(message: problem?.message, isPayment: codes.contains { Self.paymentCodes.contains($0) })
    }
}
