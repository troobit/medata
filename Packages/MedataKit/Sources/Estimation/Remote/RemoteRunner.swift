import Foundation
import Platform

/// What carries a request to a model's provider (12.10): `RemoteEstimation`'s `ProviderClient` in
/// the app, a double in tests. It sends once and does not retry; a cancelled send's reply is
/// dropped by the runner.
public protocol RemoteEstimating: Sendable {
    func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply
}

/// A provider's reply as a client reads it. `answered` means the provider gave the model's text in
/// `body`; the runner validates it.
public struct RemoteReply: Sendable, Equatable {
    /// `answered`, `invalid`, `rate_limited`, `refused` or `network_error`; never `timeout`.
    public var outcome: RemoteOutcome
    /// The model's answer text.
    public var body: String?
    /// The model the provider says answered.
    public var reportedModel: String?
    public var inputTokens: Int?
    public var outputTokens: Int?
    /// The provider's words for `refused`.
    public var reason: String?

    public init(
        outcome: RemoteOutcome, body: String? = nil, reportedModel: String? = nil, inputTokens: Int? = nil, outputTokens: Int? = nil,
        reason: String? = nil
    ) {
        self.outcome = outcome
        self.body = body
        self.reportedModel = reportedModel
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.reason = reason
    }
}

/// Remote estimation as it stood at the shutter tap (12.1, 13.2, 13.10): a later change applies from
/// the next capture.
public struct RemoteSettings: Sendable, Equatable {
    /// `remoteEstimation.timeout`'s default and range, in seconds (13.10).
    public static let defaultTimeout = 15
    public static let timeouts = 5...60
    public static let timeoutStep = 5

    public var on: Bool
    /// The selected entry.
    public var model: RemoteModel
    /// The longest the answer is waited for.
    public var timeout: Duration
    /// Whether a key is stored for the selected entry's provider.
    public var hasKey: Bool

    public init(on: Bool, model: RemoteModel, timeout: Duration, hasKey: Bool) {
        self.on = on
        self.model = model
        self.timeout = timeout
        self.hasKey = hasKey
    }
}

/// Sends one request per attempt to the selected model and keeps time (12.1, 12.7, 12.9, 14.2). It is
/// the only holder of a `RemoteEstimating` (12.10), and `CaptureFlow`'s `startRemote` effect is its
/// only caller.
public struct RemoteRunner: Sendable {
    /// What a request ended with: its record, not yet applied, and the answer where it is valid.
    public struct Result: Sendable, Equatable {
        public var record: RemoteRecord
        public var answer: RemoteAnswer?
    }

    let estimating: any RemoteEstimating
    let log: Log
    let now: @Sendable () -> Date

    public init(estimating: any RemoteEstimating, log: Log, now: @escaping @Sendable () -> Date = { Date() }) {
        self.estimating = estimating
        self.log = log
        self.now = now
    }

    /// Whether a request follows the outcome (12.1, 12.8): the switch on, a key stored for the
    /// selected entry's provider, and an estimate or a refusal that allows a request.
    public static func due(settings: RemoteSettings, outcome: EstimateOutcome) -> Bool {
        guard settings.on, settings.hasKey else { return false }
        return switch outcome {
        case .estimate: true
        case .refused(let reason, _): reason.allowsRemoteWithoutVolumes
        case .failed: false
        }
    }

    /// Sends `request` to `model` once, with no retry, and waits no longer than `timeout` (12.7,
    /// 14.2): at the timeout the send is cancelled and whatever it gives later is dropped. A reply
    /// the client calls answered is `invalid` unless its text passes `RemoteAnswer.validate`. Logs
    /// the wait as the `remote` stage.
    public func run(_ request: RemoteRequest, to model: RemoteModel, timeout: Duration, attempt: UUID) async -> Result {
        let sentAt = now()
        let start = ContinuousClock.now
        log.info("stage.start", .id(attempt), .code("remote"))
        let reply = await firstReply(request, model, within: timeout)
        let milliseconds = Int((ContinuousClock.now - start) / .milliseconds(1))
        log.info("stage.end", .id(attempt), .code("remote"), .ms(milliseconds))
        var outcome = reply?.outcome ?? .timeout
        var answer: RemoteAnswer?
        if outcome == .answered {
            answer = try? RemoteAnswer.validate(reply?.body ?? "", numbers: request.numbers)
            if answer == nil { outcome = .invalid }
        }
        let record = RemoteRecord(
            provider: model.provider.rawValue, modelIdentifier: model.modelIdentifier, tag: model.tag,
            wordingVersion: request.wordingVersion, sentAt: sentAt, duration: milliseconds, inputTokens: reply?.inputTokens,
            outputTokens: reply?.outputTokens, answer: reply?.body, outcome: outcome, applied: nil, way: nil,
            reason: outcome == .refused ? reply?.reason : nil
        )
        return Result(record: record, answer: answer)
    }

    /// The send's reply, or nil where the timeout passes first. The wait ends at the timeout even
    /// where the send does not stop when cancelled.
    private func firstReply(_ request: RemoteRequest, _ model: RemoteModel, within timeout: Duration) async -> RemoteReply? {
        await Deadline.value(within: timeout) { [estimating] in await estimating.send(request, to: model) }
    }
}
