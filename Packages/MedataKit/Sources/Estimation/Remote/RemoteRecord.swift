import Foundation

/// How a remote request ended (12.9). A rejected key and a failed payment are `refused`.
public enum RemoteOutcome: String, Sendable, Codable {
    case answered, timeout, invalid, refused
    case rateLimited = "rate_limited"
    case networkError = "network_error"
}

/// Who applied a remote answer: the estimate order, before the review, or the user with `Use <model tag>` (12.4).
public enum RemoteApplied: String, Sendable, Codable {
    case order, user
}

/// The record of a meal's one remote request (12.9).
public struct RemoteRecord: Sendable, Codable, Equatable {
    public var provider: String
    /// The exact model identifier sent.
    public var modelIdentifier: String
    public var tag: String
    public var wordingVersion: String
    /// Kept to the millisecond.
    public var sentAt: Date
    public var durationMs: Int
    public var inputTokens: Int?
    public var outputTokens: Int?
    /// The answer text.
    public var answer: String?
    public var outcome: RemoteOutcome
    /// Nothing while the answer is not applied.
    public var applied: RemoteApplied?
    public var way: RemoteWay?
    /// The provider's words for `refused`.
    public var reason: String?

    public init(
        provider: String, modelIdentifier: String, tag: String, wordingVersion: String, sentAt: Date, durationMs: Int,
        inputTokens: Int? = nil, outputTokens: Int? = nil, answer: String? = nil, outcome: RemoteOutcome,
        applied: RemoteApplied? = nil, way: RemoteWay? = nil, reason: String? = nil
    ) {
        self.provider = provider
        self.modelIdentifier = modelIdentifier
        self.tag = tag
        self.wordingVersion = wordingVersion
        self.sentAt = sentAt
        self.durationMs = durationMs
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.answer = answer
        self.outcome = outcome
        self.applied = applied
        self.way = way
        self.reason = reason
    }
}
