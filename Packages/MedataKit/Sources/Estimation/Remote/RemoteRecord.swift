import Foundation

/// How a remote request ended (12.9).
public enum RemoteOutcome: String, Sendable, Codable {
    case answered, timeout, invalid
    case rateLimited = "rate_limited"
    /// The provider declined, a rejected key or a failed payment included.
    case refused
    case networkError = "network_error"
}

/// Who applied a remote answer: the estimate order, before the review, or the user with
/// `Use <model tag>` (12.4).
public enum AppliedBy: String, Sendable, Codable {
    case order, user
}

/// A meal's remote request as recorded (12.9), in the `meal_remote` table. It is written once, with
/// the meal; nothing changes it afterwards.
public struct RemoteRecord: Sendable, Codable, Equatable {
    public var provider: String
    /// The exact model identifier sent.
    public var modelIdentifier: String
    /// Lowercase, as it stood when the answer was made (12.11).
    public var tag: String
    public var wordingVersion: String
    public var sentAt: Date
    /// Time taken, in milliseconds.
    public var duration: Int
    public var inputTokens: Int?
    public var outputTokens: Int?
    /// The model's answer text.
    public var answer: String?
    public var outcome: RemoteOutcome
    /// Nil while the answer was not applied.
    public var applied: AppliedBy?
    /// The way it was applied (12.12).
    public var way: RemoteWay?
    /// The provider's words for `refused`.
    public var reason: String?

    public init(
        provider: String, modelIdentifier: String, tag: String, wordingVersion: String, sentAt: Date, duration: Int,
        inputTokens: Int?, outputTokens: Int?, answer: String?, outcome: RemoteOutcome, applied: AppliedBy?, way: RemoteWay?,
        reason: String?
    ) {
        self.provider = provider
        self.modelIdentifier = modelIdentifier
        self.tag = tag
        self.wordingVersion = wordingVersion
        self.sentAt = sentAt
        self.duration = duration
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.answer = answer
        self.outcome = outcome
        self.applied = applied
        self.way = way
        self.reason = reason
    }
}
