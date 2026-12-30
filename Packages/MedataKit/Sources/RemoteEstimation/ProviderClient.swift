import Estimation
import Foundation

/// Carries a request to one provider, with the user's own key (estimation 12.1, 13.5). It sends to
/// the provider's own endpoint and follows no redirect, names the entry's exact model, asks for no
/// other in its place and tries once. The request holds no device or user identifier, and nothing here writes a log line.
public struct ProviderClient: RemoteEstimating {
    private let format: any ProviderFormat
    private let configuration: URLSessionConfiguration

    /// `configuration` is replaced in tests.
    public init(provider: RemoteProvider, key: String, configuration: URLSessionConfiguration = .ephemeral) {
        format = Self.format(provider, key: key)
        // The runner decides how long an answer is waited for, up to 60 seconds.
        configuration.timeoutIntervalForRequest = 60
        self.configuration = configuration
    }

    public func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply {
        guard let body = try? Self.body(request, model: model.modelIdentifier, in: format) else {
            return RemoteReply(outcome: .invalid)
        }
        return await post(body)
    }

    /// Carries a food's question to the model's provider, with web search allowed (lookup 3.3).
    public func ask(_ request: FoodFigureRequest, of model: RemoteModel) async -> RemoteReply {
        guard let object = try? format.body(request, model: model.modelIdentifier),
              let body = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        else { return RemoteReply(outcome: .invalid) }
        return await post(body)
    }

    private func post(_ body: Data) async -> RemoteReply {
        var post = URLRequest(url: format.endpoint)
        post.httpMethod = "POST"
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in format.headers { post.setValue(value, forHTTPHeaderField: name) }
        post.httpBody = body
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: post), let status = (response as? HTTPURLResponse)?.statusCode else {
            return RemoteReply(outcome: .networkError)
        }
        return status == 200 ? format.reply(data) : Self.failure(status, format.failure(data))
    }

    /// The body a request to `model` is sent with, which holds no key. Its keys are sorted, so the
    /// same request always gives the same bytes (training 8.8).
    public static func body(_ request: RemoteRequest, for model: RemoteModel) throws -> Data {
        try body(request, model: model.modelIdentifier, in: format(model.provider, key: ""))
    }

    private static func body(_ request: RemoteRequest, model: String, in format: any ProviderFormat) throws -> Data {
        try JSONSerialization.data(withJSONObject: format.body(request, model: model), options: [.sortedKeys])
    }

    private static func format(_ provider: RemoteProvider, key: String) -> any ProviderFormat {
        switch provider {
        case .anthropic: AnthropicFormat(key: key)
        case .openai: OpenAIFormat(key: key)
        }
    }

    /// The outcome of an answer that is an error. A rejected key, a failed payment, a spending
    /// limit reached and a request the provider will not take are `refused`, with its own words.
    private static func failure(_ status: Int, _ failure: ProviderFailure) -> RemoteReply {
        switch status {
        case 429 where !failure.isPayment: RemoteReply(outcome: .rateLimited)
        case 400..<500: RemoteReply(outcome: .refused, reason: failure.message ?? "HTTP \(status)")
        default: RemoteReply(outcome: .networkError)
        }
    }
}

/// What a provider's error body says.
struct ProviderFailure {
    var message: String?
    /// A 429 for want of credit or for a spending limit, not for the request rate.
    var isPayment = false
}

/// One provider's form of the request and its answer.
protocol ProviderFormat: Sendable {
    var endpoint: URL { get }
    /// With the key.
    var headers: [String: String] { get }
    func body(_ request: RemoteRequest, model: String) throws -> [String: Any]
    /// The body of a food's question: text alone, with the provider's web search switched on.
    func body(_ request: FoodFigureRequest, model: String) throws -> [String: Any]
    /// Reads the body of an answer with status 200.
    func reply(_ data: Data) -> RemoteReply
    func failure(_ data: Data) -> ProviderFailure
}

extension ProviderFormat {
    /// The answer's schema as JSON, for the body.
    static func schema() throws -> Any {
        try JSONSerialization.jsonObject(with: Data(RemoteAnswer.schema.utf8))
    }

    static func foodSchema() throws -> Any {
        try JSONSerialization.jsonObject(with: Data(FoodFigureRequest.schema.utf8))
    }
}
