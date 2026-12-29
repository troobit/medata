import Foundation
import Platform
import Testing
@testable import Estimation

/// `RemoteRunner`: when a request is due, its one send, its timeout and its record (estimation 12.1, 12.7, 12.9, 13.10, 14.2).
struct RemoteRunnerTests {
    /// Answers with `reply`, once `hold` ends where it is held, whether or not it is cancelled meanwhile.
    private struct Double: RemoteEstimating {
        var reply: RemoteReply
        var hold: Task<Void, Never>?
        let sent = Recorder<RemoteRequest>()
        let cancelled = Recorder<Bool>()

        func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply {
            sent.add(request)
            if let hold {
                await withTaskCancellationHandler {
                    await hold.value
                } onCancel: {
                    cancelled.add(true)
                }
            }
            return reply
        }
    }

    private static let model = RemoteModel(
        id: "one", provider: .anthropic, modelIdentifier: "claude-sonnet-5-6", displayName: "Claude Sonnet 5.6", tag: "sonnet5.6"
    )
    private static let text = #"{"foods":[{"number":1,"name":"Dal","closest":"lentils","grams":80,"carbohydrate":14}],"added":[]}"#
    private let database: FoodDatabase
    private let lines = Recorder<String>()

    init() throws {
        database = try Fixtures.foodDatabase()
    }

    private func settings(isOn: Bool = true, hasKey: Bool = true, timeout: Duration = .seconds(600)) -> RemoteSettings {
        RemoteSettings(isOn: isOn, model: Self.model, hasKey: hasKey, timeout: timeout)
    }

    private func attempt(_ outcome: ((Estimate) -> EstimateOutcome)? = nil, order: PathOrder = .default) throws -> AttemptRecord {
        let size = PixelSize(width: 8, height: 6)
        var input = TestMeal.input()
        input.top.photo = try TestPhoto.encode(TestPhoto.gradient(width: 8, height: 6), width: 8, height: 6, type: "public.png")
        var estimate = TestMeal.estimate([TestMeal.food(1, "white_rice", volume: 100, in: database)], order: order, in: database)
        estimate.photoSize = size
        estimate.top = FoodMask(size: size, photo: size, classes: (0..<48).map { $0 % 8 < 4 ? 0 : UInt8(FoodList.background) })
        return AttemptRecord(
            input: input, modelOutputs: nil, outcome: outcome?(estimate) ?? .estimate(estimate), scaleAtSurface: 0.7, durations: [],
            context: AttemptContext(foodDatabase: Data(), foodDatabaseEdition: "", order: .default, foodListVersion: "", buildStamp: "")
        )
    }

    private func run(_ client: Double, _ attempt: AttemptRecord, settings: RemoteSettings? = nil) async -> RemoteResult? {
        let log = Log(category: "Capture") { [lines] _, line in lines.add(line) }
        return await RemoteRunner(client: client, log: log).run(attempt, settings: settings ?? self.settings(), database: database)
    }

    private func answered(_ body: String = text, model: String = "claude-sonnet-5-6") -> RemoteReply {
        RemoteReply(outcome: .answered, body: body, reportedModel: model, inputTokens: 1800, outputTokens: 240)
    }

    @Test func aRequestIsDueWithTheSwitchOnAKeyAndAResultThatAllowsOne() throws {
        let estimate = try attempt().outcome
        #expect(RemoteRunner.due(settings: settings(), outcome: estimate))
        #expect(!RemoteRunner.due(settings: settings(isOn: false), outcome: estimate))
        #expect(!RemoteRunner.due(settings: settings(hasKey: false), outcome: estimate))
        for reason in RefusalReason.allCases {
            #expect(RemoteRunner.due(settings: settings(), outcome: .refused(reason, partial: nil)) == reason.allowsRemoteWithoutVolumes)
        }
        for kind in ["segmenter.failed", "segmenter.timeout"] {
            let failed = try attempt { .failed(kind: kind, partial: $0) }.outcome
            #expect(RemoteRunner.due(settings: settings(), outcome: failed))
            #expect(!RemoteRunner.due(settings: settings(isOn: false), outcome: failed))
            #expect(!RemoteRunner.due(settings: settings(hasKey: false), outcome: failed))
        }
        #expect(!RemoteRunner.due(settings: settings(), outcome: .failed(kind: "photo.unreadable", partial: nil)))
    }

    @Test func nothingIsSentWhenNoneIsDue() async throws {
        let client = Double(reply: answered())
        #expect(await run(client, try attempt(), settings: settings(isOn: false)) == nil)
        #expect(await run(client, try attempt { .refused(.noFood, partial: $0) }) == nil)
        #expect(await run(client, try attempt { _ in .failed(kind: "photo.unreadable", partial: nil) }) == nil)
        #expect(client.sent.all.isEmpty)
    }

    @Test func anAnswerIsRecordedWithEverythingAboutItsRequest() async throws {
        let client = Double(reply: answered())
        let before = Date()
        let result = try #require(await run(client, try attempt()))
        #expect(client.sent.all.count == 1)
        #expect(client.sent.all.first?.foods == [.init(number: 1, cubicCentimetres: 100)])
        #expect(client.sent.all.first?.scaleAtSurface == 0.7)
        #expect(result.answer?.foods.map(\.name) == ["Dal"])
        let record = result.record
        #expect(record.provider == "anthropic")
        #expect(record.modelIdentifier == "claude-sonnet-5-6")
        #expect(record.tag == "sonnet5.6")
        #expect(record.wordingVersion == RemoteRequest.wording)
        #expect(record.sentAt >= before && record.sentAt <= Date())
        #expect(record.durationMs >= 0)
        #expect(record.inputTokens == 1800 && record.outputTokens == 240)
        #expect(record.answer == Self.text)
        #expect(record.outcome == .answered)
        #expect(record.applied == nil && record.way == nil && record.reason == nil)
        #expect(lines.all.contains { $0.hasPrefix("event=stage.start") && $0.hasSuffix("code=remote") })
        #expect(lines.all.contains { $0.hasPrefix("event=stage.end") && $0.contains("code=remote ms=") })
    }

    /// Lasts until it is cancelled.
    private func hold() -> Task<Void, Never> {
        Task { try? await Task.sleep(for: .seconds(3600)) }
    }

    @Test(.timeLimit(.minutes(5))) func aReplyAfterTheTimeoutIsDroppedAndTheSendIsCancelled() async throws {
        let hold = hold()
        defer { hold.cancel() }
        let client = Double(reply: answered(), hold: hold)
        let result = try #require(await run(client, try attempt(), settings: settings(timeout: .milliseconds(200))))
        // The send ignores its cancellation and is still held; the runner did not wait for it.
        #expect(result.record.outcome == .timeout)
        #expect(result.record.answer == nil && result.answer == nil)
        while client.cancelled.all.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(client.sent.all.count == 1)
        #expect(client.cancelled.all == [true])
    }

    @Test(.timeLimit(.minutes(5))) func aCancelledRunEndsAtOnceWithNothing() async throws {
        let hold = hold()
        defer { hold.cancel() }
        let client = Double(reply: answered(), hold: hold)
        let attempt = try attempt()
        let running = Task { await run(client, attempt) }
        while client.sent.all.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        running.cancel()
        // The send is still held.
        #expect(await running.value == nil)
    }

    @Test(arguments: [RemoteOutcome.refused, .rateLimited, .networkError, .invalid])
    func anyOtherOutcomeIsRecordedAndNotTriedAgain(outcome: RemoteOutcome) async throws {
        let client = Double(reply: RemoteReply(outcome: outcome, reason: outcome == .refused ? "Your credit is used up." : nil))
        let result = try #require(await run(client, try attempt()))
        #expect(result.record.outcome == outcome)
        #expect(result.record.reason == (outcome == .refused ? "Your credit is used up." : nil))
        #expect(result.answer == nil)
        #expect(client.sent.all.count == 1)
    }

    @Test func anAnswerThatBreaksARuleOrComesFromAnotherModelIsInvalid() async throws {
        for reply in [answered("{}"), answered(model: "claude-sonnet-5-5"), RemoteReply(outcome: .answered, body: Self.text)] {
            let result = try #require(await run(Double(reply: reply), try attempt()))
            #expect(result.record.outcome == .invalid)
            #expect(result.record.answer == reply.body)
            #expect(result.answer == nil)
        }
    }

    /// A provider can answer an undated identifier with the dated version it stands for (13.5).
    @Test(arguments: [
        ("claude-sonnet-5-6-2026-08-14", RemoteOutcome.answered), ("claude-sonnet-5-6-20260814", .invalid), ("claude-sonnet-5-6-mini", .invalid),
        ("claude-sonnet-5-6-2026-08-14-mini", .invalid),
    ])
    func aReplyFromADatedVersionOfTheModelIsTaken(reported: String, outcome: RemoteOutcome) async throws {
        let result = try #require(await run(Double(reply: answered(model: reported)), try attempt()))
        #expect(result.record.outcome == outcome)
        #expect((result.answer != nil) == (outcome == .answered))
        // The meal names the entry's identifier, whatever version answered.
        #expect(result.record.modelIdentifier == "claude-sonnet-5-6")
    }

    @Test func theDraftHoldsTheAnswerOrAppliesItByTheOrder() async throws {
        let held = try attempt()
        let result = try #require(await run(Double(reply: answered()), held))
        let draft = try #require(result.draft(for: held.input, held.outcome, database: database))
        #expect(draft.corrections.isEmpty)
        #expect(draft.heldAnswer == result.answer)
        #expect(draft.remote == result.record)

        let placed = try attempt(order: PathOrder(entries: [.remote("claude-sonnet-5-6", way: .named), .method(.depth)]))
        let applied = try #require(result.draft(for: placed.input, placed.outcome, database: database))
        #expect(applied.corrections.count == 1)
        #expect(applied.heldAnswer == nil)
        #expect(applied.remote?.applied == .order)
        #expect(applied.remote?.way == .named)
    }

    @Test func aFailedRequestLeavesTheEstimateWithItsRecordAndLeavesARefusalOrAnError() async throws {
        let attempt = try attempt()
        let result = try #require(await run(Double(reply: RemoteReply(outcome: .networkError)), attempt))
        let draft = try #require(result.draft(for: attempt.input, attempt.outcome, database: database))
        #expect(draft.remote?.outcome == .networkError)
        #expect(draft.corrections.isEmpty && draft.heldAnswer == nil)
        let refused = try self.attempt { .refused(.noScale, partial: $0) }
        #expect(result.draft(for: refused.input, refused.outcome, database: database) == nil)
        let failed = try self.attempt { .failed(kind: "segmenter.failed", partial: $0) }
        #expect(result.draft(for: failed.input, failed.outcome, database: database) == nil)
    }

    @Test(arguments: [nil, "segmenter.failed", "segmenter.timeout"])
    func afterARefusalOrAFailureTheAddedFoodsBecomeTheMealWithTheirOutlinesOnThePhotoAsItIsKept(failure: String?) async throws {
        let refused = try attempt { partial in failure.map { .failed(kind: $0, partial: partial) } ?? .refused(.noScale, partial: partial) }
        let client = Double(reply: answered("""
        {"foods":[],"added":[{"name":"Dal","closest":"lentils","grams":80,"carbohydrate":14,"outline":[{"x":0.25,"y":0},{"x":1,"y":0},{"x":1,"y":1}]}]}
        """))
        let result = try #require(await run(client, refused))
        #expect(client.sent.all.first?.foods == [] && client.sent.all.first?.scaleAtSurface == nil)
        let draft = try #require(result.draft(for: refused.input, refused.outcome, database: database))
        #expect(draft.estimate.degraded == .measurements)
        // The photo is shown turned a quarter clockwise, so the top of what the model saw is the photo's left edge.
        let state = MealState(estimate: draft.estimate, corrections: draft.corrections, database: database)
        #expect(state.rows.first?.outline == [PixelPoint(x: 0, y: 0.75), PixelPoint(x: 0, y: 0), PixelPoint(x: 1, y: 0)])
    }
}
