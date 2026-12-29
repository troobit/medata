import ArgumentParser
import Foundation
import GRDB
import RemoteEstimation
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// `medata remote-score`: corpus captures sent to one remote model, each answer kept and scored in
/// both ways beside the phone's own figure (training 8.6 to 8.10). No test sends anything.
struct RemoteScoreTests {
    private let test: TestCorpus
    private let model = TestRemote.model

    init() throws {
        test = try TestCorpus()
    }

    /// A weighed capture on the scoring side, `more` grams of carbohydrate above the phone's estimate.
    @discardableResult
    private func add(more: Double? = 5, corrections: [Correction] = [], use: CaptureUse? = nil, path: CapturePath = .oneView) async throws -> AttemptRecord {
        let record = try await TestCapture.richRecord(TestFoods.attempt(on: .score), path: path)
        let weighed = try more.map { TestFoods.weighed(record.input.attempt, carbohydrate: try #require(try record.estimate.totals.carbohydrate) + $0) }
        try test.add(record, weighed: weighed, corrections: corrections, use: use)
        return record
    }

    private func score(_ client: TestRemote?, order: EstimateOrder = .default, _ attempts: [UUID] = []) async throws -> Report {
        try await RemoteScore(model: model, client: client, order: order).report(attempts, in: test.corpus)
    }

    private func rows() throws -> [RemoteScoreRow] {
        try test.read { try RemoteScoreRow.fetchAll($0, sql: "SELECT * FROM remote_scores ORDER BY attempt") }
    }

    private func kept(_ row: RemoteScoreRow) throws -> KeptAnswer {
        try JSONDecoder().decode(KeptAnswer.self, from: Data(contentsOf: test.corpus[row.file]))
    }

    // MARK: the request

    /// 8.6: what is sent is what the phone would send of the attempt as the incumbent order gives it.
    @Test func theRequestIsThePhonesWithTheVolumesOfTheMethodTheOrderChooses() async throws {
        let record = try await add()
        let database = TestCapture.databaseWithRicherChips()
        let (byDepth, byOwn) = (TestRemote(), TestRemote())
        _ = try await score(byDepth)
        let replayed = try await Replay(order: .default).run(try #require(try test.corpus.openBundle(record.input.attempt)))
        let expected = try RemoteRequest(input: replayed.input, outcome: replayed.outcome, scaleAtSurface: replayed.scaleAtSurface, database: database)
        #expect(byDepth.sent == [expected])
        #expect(try rows().map(\.method) == ["depth"])

        let other = try TestCorpus(copying: test)
        _ = try await RemoteScore(model: model, client: byOwn, order: .ownFirst).report([], in: other.corpus)
        let byOrder = try await Replay(order: .ownFirst).run(try #require(try test.corpus.openBundle(record.input.attempt)))
        let (depth, own) = (try #require(try replayed.estimate.foods.first?.volume), try #require(try byOrder.estimate.foods.first?.volume))
        #expect(try byOrder.estimate.chosenMethod == .own && own < depth * 0.9)
        #expect(byOwn.sent.map { $0.foods.map(\.cubicCentimetres) } == [[own]] && expected.foods.map(\.cubicCentimetres) == [depth])
        #expect(try other.read { try String.fetchAll($0, sql: "SELECT method FROM remote_scores") } == ["own"])
    }

    // MARK: kept answers

    /// 8.8: the file is named by the checksum of the body it holds, and is read in place of a second call.
    @Test func anAnswerIsKeptWithItsRequestAndASecondRunMakesNoCall() async throws {
        let record = try await add()
        let client = TestRemote()
        let first = try await score(client)
        let row = try #require(try rows().first)
        #expect(try rows().count == 1 && client.sent.count == 1)
        #expect(row.file == "remote/\(record.input.attempt.uuidString)/claude-sonnet-5-6/\(row.requestSha256).json")
        let file = try kept(row)
        #expect(Data(file.request.utf8).sha256 == row.requestSha256)
        #expect(Data(file.request.utf8) == (try ProviderClient.body(try #require(client.sent.first), for: model)))
        #expect(file.record.inputTokens == 1800 && file.record.outputTokens == 240 && file.record.outcome == .answered)
        #expect(row.latencyMs == file.record.durationMs && row.outcome == "answered" && !row.rescore && row.cost == nil)
        #expect(try first.rows("answers").first?["calls"] as? Int == 1)

        let second = try await score(client)
        #expect(client.sent.count == 1)
        #expect(try second.rows("answers").first?["calls"] as? Int == 0)
        #expect(try second.rows("figures").map { $0["mean_absolute_error"] as? Double } == first.rows("figures").map { $0["mean_absolute_error"] as? Double })
    }

    @Test func offlineMakesNoCallAndReportsFromWhatIsKept() async throws {
        let (first, second) = (try await add(), try await add())
        let online = try await score(TestRemote(), [first.input.attempt])
        let offline = try await score(nil)
        #expect(try rows().count == 1)
        #expect(try offline.rows("figures").map { $0["captures"] as? Int } == [1, 1])
        #expect(try offline.rows("figures").map { $0["mean_absolute_error"] as? Double } == online.rows("figures").map { $0["mean_absolute_error"] as? Double })
        #expect(try offline.status(of: first.input.attempt) == "kept" && offline.status(of: second.input.attempt) == "no kept answer")
        #expect(offline.skips == ["no kept answer": 1])
    }

    // MARK: figures

    /// 8.6, 8.7. With `d` the phone's total, by rice at 30 g per 100 g: named, the same volume is
    /// chips at 60 g per 100 g, so 2d; whole, the answer's own 50 g. The meal weighed d + 5.
    @Test func oneAnswerIsScoredWholeAndNamedBesideThePhonesFigure() async throws {
        var total = 0.0
        for _ in 0..<2 { total = try #require(try await add().estimate.totals.carbohydrate) }
        #expect(total > 12 && abs(50 - total - 5) > 5)
        let figures = try await score(TestRemote()).rows("figures")
        #expect(figures.map { $0["way"] as? String } == ["whole", "named"])
        #expect(figures.allSatisfy { $0["path"] as? String == "oneView" && $0["captures"] as? Int == 2 && $0["model"] as? String == "claude-sonnet-5-6" })
        #expect(figures.allSatisfy { abs(($0["on_device_mean_absolute_error"] as? Double ?? 0) - 5) < 1e-9 })
        #expect(abs(try #require(figures[0]["mean_absolute_error"] as? Double) - abs(50 - total - 5)) < 1e-9)
        #expect(abs(try #require(figures[1]["mean_absolute_error"] as? Double) - (total - 5)) < 1e-9)
        #expect(figures.map { $0["verdict"] as? String } == ["not eligible", "not eligible"])
    }

    /// 8.7: no greater than the phone's is eligible, and one capture measures nothing (1.3).
    @Test func theVerdictIsEligibleNotEligibleOrNotMeasured() async throws {
        // The answer names what the phone named, so the named figure is the phone's own.
        let same = TestRemote { request in
            #"{"foods":[\#(request.foods.map { #"{"number":\#($0.number),"name":"Rice","closest":null,"grams":1,"carbohydrate":1}"# }.joined(separator: ","))],"added":[]}"#
        }
        try await add()
        #expect(try await score(same).rows("figures").map { $0["verdict"] as? String } == ["not measured", "not measured"])
        try await add()
        let figures = try await score(same).rows("figures")
        #expect(figures.map { $0["verdict"] as? String } == ["not eligible", "eligible"])
        #expect(figures[1]["mean_absolute_error"] as? Double == figures[1]["on_device_mean_absolute_error"] as? Double)
        #expect(try await score(same).text.hasSuffix(Report.weighedByChoice))
    }

    /// 7.6, 8.6: a capture on the fit side, one not weighed and a refusal are sent and are in no error figure.
    @Test func onlyWeighedCapturesOnTheScoringSideAreInTheErrorFigures() async throws {
        try await add()
        try await add(more: nil)
        let fit = try await TestCapture.richRecord(TestFoods.attempt(on: .fit))
        try test.add(fit, weighed: TestFoods.weighed(fit.input.attempt, carbohydrate: 40))
        let client = TestRemote()
        let report = try await score(client)
        #expect(client.sent.count == 3)
        #expect(try report.rows("figures").map { $0["captures"] as? Int } == [1, 1])
    }

    /// 8.6, Q60: of the foods the user changed to one of the food list, those the answer's closest food names.
    @Test func theShareOfRelabelledFoodsNamedCorrectlyLeavesOutFoodsOutsideTheList() async throws {
        func changed(to choice: FoodChoice) -> [Correction] { [Correction(change: .food(row: 1, to: choice, from: .allFoods))] }
        try await add(more: nil, corrections: changed(to: .listed("chips")))
        try await add(more: nil, corrections: changed(to: .listed("peas")))
        try await add(more: nil, corrections: changed(to: .listed("cofid_11_999")))
        try await add(more: nil, corrections: changed(to: .named("Stew")))
        try await add(more: nil, corrections: [Correction(change: .keepEstimate(row: 1))])
        let naming = try #require(try await score(TestRemote()).rows("naming").first)
        #expect(naming["path"] as? String == "oneView" && naming["foods"] as? Int == 2)
        #expect(naming["named_correctly"] as? Double == 0.5 && naming["on_device_named_correctly"] as? Double == 0)
    }

    /// 8.6: an answer that is not valid is kept and counted, and is in no figure.
    @Test func theShareOfInvalidAnswersTheLatencyAndTheCostAreReported() async throws {
        let (good, bad) = (try await add(), try await add())
        _ = try await score(TestRemote(), [good.input.attempt])
        let broken = TestRemote { _ in "not an answer" }
        let report = try await score(broken, [bad.input.attempt])
        #expect(try report.rows("answers").first?["invalid_share"] as? Double == 1)
        let all = try #require(try await score(nil).rows("answers").first)
        #expect(all["answers"] as? Int == 2 && all["invalid_share"] as? Double == 0.5)
        let latencies = try rows().compactMap(\.latencyMs).sorted()
        #expect(latencies.count == 2 && all["median_latency_ms"] as? Double == Double(latencies[0] + latencies[1]) / 2)
        // No provider reports a cost; the tokens it does report are given.
        #expect(all["cost_per_call"] is NSNull && all["input_tokens"] as? Double == 1800 && all["output_tokens"] as? Double == 240)
        #expect(try rows().map(\.outcome).sorted() == ["answered", "invalid"])
        #expect(try await score(nil).rows("figures").map { $0["captures"] as? Int } == [1, 1])
    }

    // MARK: the key

    private static let key = "not a real key, 0123456789"

    /// The provider's own client, with every request met inside this process.
    private func provider(_ server: StubProtocol.Server) -> ProviderClient {
        ProviderClient(provider: .anthropic, key: Self.key, configuration: server.configuration)
    }

    /// 8.9: the key goes in the request's header and nowhere else.
    @Test func theKeyIsInNoKeptFileReportOrIndexRow() async throws {
        try await add()
        let server = StubProtocol.Server { request in
            let sent = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
            let message: [String: Any] = [
                "id": "msg_1", "type": "message", "role": "assistant", "model": sent?["model"] ?? "", "stop_reason": "end_turn",
                "content": [["type": "text", "text": #"{"foods":[{"number":1,"name":"Chips","closest":"chips","grams":200,"carbohydrate":50}],"added":[]}"#]],
                "usage": ["input_tokens": 1800, "output_tokens": 240],
            ]
            return (200, [:], (try? JSONSerialization.data(withJSONObject: message)) ?? Data())
        }
        let report = try await RemoteScore(model: model, client: provider(server), order: .default).report([], in: test.corpus)
        #expect(server.requests.map { $0.headers["x-api-key"] } == [Self.key])
        #expect(try rows().map(\.outcome) == ["answered"])
        let row = try #require(try rows().first)
        #expect(Data(try kept(row).request.utf8) == server.requests.first?.body)

        let key = Data(Self.key.utf8)
        #expect(!report.text.contains(Self.key))
        #expect(try report.json().range(of: key) == nil)
        let folder = test.corpus.folder.path(percentEncoded: false)
        let files = try FileManager.default.subpathsOfDirectory(atPath: folder)
        #expect(files.contains(row.file) && files.contains("index.sqlite"))
        for file in files {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: test.corpus[file].path(percentEncoded: false), isDirectory: &isFolder), !isFolder.boolValue else { continue }
            #expect(try Data(contentsOf: test.corpus[file]).range(of: key) == nil, "\(file)")
        }
    }

    @Test func theKeyIsReadFromTheEnvironmentForTheModelsProvider() throws {
        let environment = ["ANTHROPIC_API_KEY": "a-key", "OPENAI_API_KEY": "o-key"]
        #expect(try RemoteScore.key(for: .anthropic, in: environment) == "a-key")
        #expect(try RemoteScore.key(for: .openai, in: environment) == "o-key")
        #expect(throws: Refusal.self) { try RemoteScore.key(for: .anthropic, in: ["OPENAI_API_KEY": "o-key"]) }
        #expect(throws: Refusal.self) { try RemoteScore.key(for: .openai, in: ["OPENAI_API_KEY": ""]) }
    }

    /// 8.9: the command ends with an error, which is a status that is not 0, before a capture is read.
    @Test func withNoKeyTheCommandEndsBeforeAnyCall() async throws {
        try await add()
        let command = try RemoteScoreCommand.parse(["--model", "claude-sonnet-5-6", "--corpus", test.corpus.folder.path(percentEncoded: false)])
        await #expect(throws: Refusal.self) { try await command.run(environment: [:]) }
        #expect(try rows().isEmpty)
        let offline = try RemoteScoreCommand.parse(["--model", "claude-sonnet-5-6", "--offline", "--corpus", test.corpus.folder.path(percentEncoded: false)])
        try await offline.run(environment: [:])
    }

    @Test func aModelThatIsNotOfTheBundledListIsRefused() async throws {
        let command = try RemoteScoreCommand.parse(["--model", "another-model", "--offline", "--corpus", test.corpus.folder.path(percentEncoded: false)])
        await #expect(throws: Refusal.self) { try await command.run(environment: [:]) }
    }

    // MARK: rescore

    /// 8.10: an answer to a request with another method's volumes is marked, listed and in no figure,
    /// and the next run that may call replaces it.
    @Test func anAnswerForAnotherMethodsVolumesIsMarkedListedAndReplaced() async throws {
        let (first, second) = (try await add(), try await add())
        let client = TestRemote()
        _ = try await score(client)
        let before = try rows()
        #expect(before.map(\.method) == ["depth", "depth"] && before.allSatisfy { !$0.rescore })

        let offline = try await score(nil, order: .ownFirst)
        #expect(try rows().map(\.rescore) == [true, true] && rows().map(\.method) == ["depth", "depth"])
        let listed = try offline.rows("rescore")
        #expect(Set(listed.map { $0["attempt"] as? String }) == [first.input.attempt.uuidString, second.input.attempt.uuidString])
        #expect(listed.allSatisfy { $0["method"] as? String == "depth" && $0["chosen_method"] as? String == "own" })
        #expect(try offline.rows("figures").isEmpty && offline.status(of: first.input.attempt) == "rescore")

        let online = try await score(client, order: .ownFirst)
        let after = try rows()
        #expect(client.sent.count == 4 && after.count == 2)
        #expect(after.map(\.method) == ["own", "own"] && after.allSatisfy { !$0.rescore })
        #expect(Set(after.map(\.requestSha256)).isDisjoint(with: before.map(\.requestSha256)))
        #expect(before.allSatisfy { !test.corpus[$0.file].isThere } && after.allSatisfy { test.corpus[$0.file].isThere })
        #expect(try online.rows("rescore").isEmpty && online.rows("figures").map { $0["captures"] as? Int } == [2, 2])
    }

    // MARK: left out

    /// 5.3, 1.5, 1.4: every reason is printed, and a capture marked for training is never sent.
    @Test func capturesUsedForTrainingAndStubsAreLeftOut() async throws {
        let training = try await add(use: .training)
        let gone = try await TestCapture.richRecord(UUID())
        try test.add(gone, weighed: nil, hasBundle: false)
        let stub = try await TestCapture.input()
        try test.add(await TestCapture.record(stub, models: TestModels(segmenterModel: TestSegmenter(identity: ModelIdentity(source: .stub, version: "stub")))), weighed: nil)
        let nothing = try await TestCapture.input()
        try test.add(await TestCapture.record(nothing, models: TestModels(segmenterModel: TestSegmenter(food: FoodList.background))), weighed: nil)
        let client = TestRemote()
        let report = try await score(client, [training.input.attempt, gone.input.attempt, stub.attempt, nothing.attempt, UUID()])
        #expect(client.sent.isEmpty)
        #expect(try rows().isEmpty)
        #expect(report.skipped.map(\.reason) == [
            "not in the corpus", "used for training", "stub model", "missing bundle", "not replayable", "nothing to send", "no kept answer",
        ])
        #expect(report.skipped.map(\.count) == [1, 1, 1, 1, 0, 1, 0])
        #expect(try report.status(of: training.input.attempt) == "used for training")
    }

    /// A failure of the replay is not one the phone had, and each request is paid for.
    @Test func aCaptureWhoseReplayFailsIsNotSent() async throws {
        var record = try await TestCapture.richRecord(UUID(), path: .twoView)
        record.modelOutputs?.oblique = nil
        try test.add(record, weighed: nil)
        let client = TestRemote()
        let report = try await score(client)
        #expect(client.sent.isEmpty)
        #expect(report.skips == ["nothing to send": 1])
    }

    @Test func aRemovedCaptureTakesItsAnswersWithIt() async throws {
        let record = try await add()
        _ = try await score(TestRemote())
        let file = try #require(try rows().first).file
        let corpus = test.corpus
        let removed = try await corpus.index.write { try corpus.remove(record.input.attempt, in: $0) }
        #expect(removed)
        #expect(try rows().isEmpty)
        #expect(!corpus[file].isThere)
    }
}
