import Foundation
import Platform

/// What carries a request to a provider. `RemoteEstimation` conforms; this module sends nothing itself.
public protocol RemoteEstimating: Sendable {
    func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply
}

/// What a provider answered.
public struct RemoteReply: Sendable, Equatable {
    /// `timeout` is the runner's alone.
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

/// The remote settings as they stood at the shutter tap (13.2, 13.10).
public struct RemoteSettings: Sendable, Equatable {
    public var isOn: Bool
    public var model: RemoteModel
    /// A key is stored for the model's provider.
    public var hasKey: Bool
    /// The longest a request is waited for.
    public var timeout: Duration

    public init(isOn: Bool, model: RemoteModel, hasKey: Bool, timeout: Duration) {
        self.isOn = isOn
        self.model = model
        self.hasKey = hasKey
        self.timeout = timeout
    }
}

/// What one request came to.
public struct RemoteResult: Sendable, Equatable {
    public var record: RemoteRecord
    /// The valid answer, its outlines on the photo as it is kept; nothing for any other outcome.
    public var answer: RemoteAnswer?

    /// The meal to review: the estimate with the answer applied or held (12.4), or the meal a
    /// valid answer makes of a refusal. Nothing where the refusal stands (12.8).
    public func draft(for input: CaptureInput, _ outcome: EstimateOutcome, database: FoodDatabase) -> MealDraft? {
        switch outcome {
        case .estimate(let estimate):
            var draft = MealDraft(estimate: estimate, input: input, remote: record, heldAnswer: answer)
            if let answer, let way = RemoteApplication.decide(order: estimate.order, chosen: estimate.chosenMethod, model: record.modelIdentifier) {
                draft.apply(answer, way: way, by: .order, database: database)
            }
            return draft
        case .refused(_, let partial):
            guard let answer, let partial else { return nil }
            return MealDraft(refused: partial, input: input, answer: answer, remote: record, database: database)
        case .failed:
            return nil
        }
    }
}

/// Sends an attempt's one request and waits for its answer up to the timeout (12.1, 12.7).
public struct RemoteRunner: Sendable {
    private let client: any RemoteEstimating
    private let log: Log

    public init(client: any RemoteEstimating, log: Log = Log(category: "Capture")) {
        self.client = client
        self.log = log
    }

    public static func due(settings: RemoteSettings, outcome: EstimateOutcome) -> Bool {
        settings.isOn && settings.hasKey && outcome.allowsRemote
    }

    /// Nothing where no request is due, where the photo cannot be drawn, or where the task is
    /// cancelled. There is no second try.
    @concurrent
    public func run(_ attempt: AttemptRecord, settings: RemoteSettings, database: FoodDatabase) async -> RemoteResult? {
        guard Self.due(settings: settings, outcome: attempt.outcome) else { return nil }
        let (input, model, id) = (attempt.input, settings.model, attempt.input.attempt)
        log.info("stage.start", .id(id), .code("remote"))
        let start = ContinuousClock.now
        defer { log.info("stage.end", .id(id), .code("remote"), .ms(since: start)) }
        let request: RemoteRequest
        do {
            request = try RemoteRequest(input: input, outcome: attempt.outcome, scaleAtSurface: attempt.scaleAtSurface, database: database)
        } catch {
            log.error("remote.unsent", .id(id))
            return nil
        }
        let (sentAt, sent) = (Date(), ContinuousClock.now)
        // An answer after the timeout is dropped.
        let reply = await Deadline.value(by: start + settings.timeout) { [client] in await client.send(request, to: model) }
        if Task.isCancelled { return nil }

        var record = RemoteRecord(
            provider: model.provider.rawValue, modelIdentifier: model.modelIdentifier, tag: model.tag, wordingVersion: request.wordingVersion,
            sentAt: sentAt, durationMs: Int((ContinuousClock.now - sent) / .milliseconds(1)), inputTokens: reply?.inputTokens,
            outputTokens: reply?.outputTokens, answer: reply?.body, outcome: reply?.outcome ?? .timeout, reason: reply?.reason
        )
        var answer: RemoteAnswer?
        if let reply, reply.outcome == .answered {
            if reply.reportedModel == model.modelIdentifier,
               let valid = try? RemoteAnswer.validate(reply.body ?? "", numbers: request.foods.map(\.number)) {
                answer = valid.turned(from: input.top.displayOrientation)
            } else {
                record.outcome = .invalid
            }
        }
        log.info("remote.finished", .id(id), .code(record.outcome.rawValue))
        return RemoteResult(record: record, answer: answer)
    }
}
