import Estimation
import Foundation

/// Anthropic's Messages API. https://platform.claude.com/docs/en/api/messages
struct AnthropicFormat: ProviderFormat {
    let key: String
    let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    var headers: [String: String] {
        ["x-api-key": key, "anthropic-version": "2026-10-21"]
    }

    func body(_ request: RemoteRequest, model: String) throws -> [String: Any] {
        [
            "model": model,
            // Thinking counts towards it.
            "max_tokens": 16000,
            "system": request.instructions,
            "messages": [["role": "user", "content": [
                ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": request.image.base64EncodedString()]],
                ["type": "text", "text": request.message],
            ]]],
            "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": try Self.schema(RemoteAnswer.schema)]],
        ]
    }

    /// https://platform.claude.com/docs/en/agents-and-tools/tool-use/web-search-tool
    func body(_ request: FoodFigureRequest, model: String) throws -> [String: Any] {
        [
            "model": model,
            "max_tokens": 16000,
            "system": request.instructions,
            "messages": [["role": "user", "content": request.message]],
            "tools": [["type": "web_search_20260318", "name": "web_search", "max_uses": 2]],
            "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": try Self.schema(FoodFigureRequest.schema)]],
        ]
    }

    private struct Message: Decodable {
        struct Block: Decodable {
            var type: String
            var text: String?
        }

        struct Usage: Decodable {
            var input_tokens: Int?
            var output_tokens: Int?
        }

        struct StopDetails: Decodable {
            var explanation: String?
        }

        var model: String
        var stop_reason: String?
        var stop_details: StopDetails?
        var content: [Block]
        var usage: Usage?
    }

    func reply(_ data: Data) -> RemoteReply {
        guard let message = try? JSONDecoder().decode(Message.self, from: data) else { return RemoteReply(outcome: .invalid) }
        // Thinking blocks may come before the answer, and so may a web search and what the model says of it.
        var reply = RemoteReply(
            outcome: .answered, body: message.content.last { $0.type == "text" }?.text, reportedModel: message.model,
            inputTokens: message.usage?.input_tokens, outputTokens: message.usage?.output_tokens
        )
        switch message.stop_reason {
        case "end_turn": break
        case "refusal":
            reply.outcome = .refused
            reply.reason = message.stop_details?.explanation ?? "The model declined to answer."
        default: reply.outcome = .invalid
        }
        return reply
    }

    private struct Failure: Decodable {
        struct Problem: Decodable {
            struct Details: Decodable {
                var error_code: String?
            }

            var message: String?
            var details: Details?
        }

        var error: Problem
    }

    func failure(_ data: Data) -> ProviderFailure {
        let problem = (try? JSONDecoder().decode(Failure.self, from: data))?.error
        return ProviderFailure(message: problem?.message, isPayment: problem?.details?.error_code == "enforced_spend_limit_reached")
    }
}
