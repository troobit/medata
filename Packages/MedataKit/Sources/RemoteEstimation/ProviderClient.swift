import Estimation
import Foundation
import Platform

/// Carries a request to one provider's own endpoint (12.1, 13.5; estimation design, Remote
/// estimation). It is given its key when it is made, sends the entry's model identifier verbatim
/// with no fallback model, sends no device or user identifier (platform 2.4), and maps the
/// provider's errors to a `RemoteOutcome`: a rejected key and a failed payment are `refused`.
public struct ProviderClient: RemoteEstimating {
    /// The most the model may write, its thinking included.
    static let maximumTokens = 16000
    /// Anthropic's API version.
    static let anthropicVersion = "2026-10-21"

    /// Keeps no cookies and no cache, and names no device. The runner keeps the timeout the user set;
    /// the session's own is above the longest of them.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 70
        configuration.timeoutIntervalForResource = 70
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.httpAdditionalHeaders = ["User-Agent": "Medata"]
        return URLSession(configuration: configuration)
    }()

    public let provider: RemoteProvider
    private let key: String
    private let session: URLSession
    private let log: Log

    public init(provider: RemoteProvider, key: String, log: Log) {
        self.init(provider: provider, key: key, log: log, session: Self.session)
    }

    init(provider: RemoteProvider, key: String, log: Log, session: URLSession) {
        self.provider = provider
        self.key = key
        self.log = log
        self.session = session
    }

    public func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply {
        let urlRequest = self.request(request, model: model.modelIdentifier)
        let reply: RemoteReply
        let status: Int
        do {
            let (data, response) = try await session.data(for: urlRequest, delegate: NoRedirects())
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            reply = Self.checked(read(data, status: status), model: model.modelIdentifier)
        } catch {
            status = 0
            reply = RemoteReply(outcome: .networkError)
        }
        log.info("remote.reply", .code(provider.rawValue), .named("status", .count(status)), .named("outcome", .code(reply.outcome.rawValue)))
        return reply
    }

    /// An answered reply from another model than the one asked for is `invalid` (13.5). OpenAI names
    /// the dated snapshot an undated identifier points to, as `gpt-6.3-astra-2026-09-12`: that is the
    /// same model.
    static func checked(_ reply: RemoteReply, model: String) -> RemoteReply {
        guard reply.outcome == .answered else { return reply }
        var checked = reply
        if !isSameModel(reply.reportedModel, model) { checked.outcome = .invalid }
        return checked
    }

    static func isSameModel(_ reported: String?, _ model: String) -> Bool {
        guard let reported else { return false }
        if reported == model { return true }
        guard reported.hasPrefix(model + "-") else { return false }
        let date = reported.dropFirst(model.count + 1)
        return date.count == 10 && date.enumerated().allSatisfy { index, character in
            [4, 7].contains(index) ? character == "-" : character.isASCII && character.isNumber
        }
    }

    // MARK: Requests

    func request(_ request: RemoteRequest, model: String) -> URLRequest {
        let image = request.image.base64EncodedString()
        let body: [String: Any]
        var urlRequest: URLRequest
        switch provider {
        case .anthropic:
            urlRequest = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            urlRequest.setValue(key, forHTTPHeaderField: "x-api-key")
            urlRequest.setValue(Self.anthropicVersion, forHTTPHeaderField: "anthropic-version")
            body = [
                "model": model, "max_tokens": Self.maximumTokens, "system": request.instructions,
                "messages": [[
                    "role": "user",
                    "content": [
                        ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": image]],
                        ["type": "text", "text": request.measurements],
                    ],
                ]],
            ]
        case .openai:
            urlRequest = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
            urlRequest.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            body = [
                "model": model, "max_output_tokens": Self.maximumTokens, "instructions": request.instructions, "store": false,
                "input": [[
                    "role": "user",
                    "content": [
                        ["type": "input_image", "image_url": "data:image/jpeg;base64,\(image)"],
                        ["type": "input_text", "text": request.measurements],
                    ],
                ]],
            ]
        }
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return urlRequest
    }

    // MARK: Replies

    func read(_ data: Data, status: Int) -> RemoteReply {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else { return failure(status: status, json: json) }
        guard let json else { return RemoteReply(outcome: .invalid) }
        let usage = json["usage"] as? [String: Any]
        var reply = RemoteReply(
            outcome: .answered, reportedModel: json["model"] as? String, inputTokens: usage?["input_tokens"] as? Int,
            outputTokens: usage?["output_tokens"] as? Int
        )
        switch provider {
        case .anthropic:
            if json["stop_reason"] as? String == "refusal" {
                reply.outcome = .refused
                let category = (json["stop_details"] as? [String: Any])?["category"] as? String
                reply.reason = "The model declined to answer" + (category.map { " (\($0))" } ?? "") + "."
                return reply
            }
            let blocks = json["content"] as? [[String: Any]] ?? []
            reply.body = Self.joined(blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String })
        case .openai:
            let content = (json["output"] as? [[String: Any]] ?? []).flatMap { $0["content"] as? [[String: Any]] ?? [] }
            if let refusal = content.first(where: { $0["type"] as? String == "refusal" }) {
                reply.outcome = .refused
                reply.reason = refusal["refusal"] as? String ?? "The model declined to answer."
                return reply
            }
            reply.body = Self.joined(content.filter { $0["type"] as? String == "output_text" }.compactMap { $0["text"] as? String })
        }
        if reply.body == nil { reply.outcome = .invalid }
        return reply
    }

    /// A status other than 200: a rejected key, a refused permission, a failed payment or a request
    /// the provider will not take is `refused` with the provider's message; the rate limit is
    /// `rate_limited`, except OpenAI's spent quota, which is a payment; the provider's own failures
    /// are `network_error`.
    private func failure(status: Int, json: [String: Any]?) -> RemoteReply {
        let error = json?["error"] as? [String: Any]
        let message = error?["message"] as? String
        if status == 429 {
            if provider == .openai, error?["code"] as? String == "insufficient_quota" {
                return RemoteReply(outcome: .refused, reason: message ?? "The account's quota is spent.")
            }
            return RemoteReply(outcome: .rateLimited)
        }
        if (400..<500).contains(status) {
            return RemoteReply(outcome: .refused, reason: message ?? "The provider refused the request (\(status)).")
        }
        return RemoteReply(outcome: .networkError)
    }

    private static func joined(_ texts: [String]) -> String? {
        texts.isEmpty ? nil : texts.joined()
    }
}
