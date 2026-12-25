import CoreML
import Foundation
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// `medata parity`: the build's models run on the Mac against what the phone recorded (training 8.11).
struct ParityTests {
    private let folder: TemporaryFolder
    private let test: TestCorpus

    init() throws {
        folder = try TemporaryFolder()
        test = try TestCorpus()
    }

    private func report(_ models: TestModels, _ named: [UUID] = []) async throws -> [String: Any] {
        let report = try await Parity(models: models.given, units: .cpuOnly).report(named, in: test.corpus)
        return try #require(JSONSerialization.jsonObject(with: report.json()) as? [String: Any])
    }

    private func rows(_ table: String, _ report: [String: Any]) throws -> [[String: Any]] {
        try #require(report[table] as? [[String: Any]])
    }

    @Test func identicalOutputsDifferByNothing() async throws {
        for path in [CapturePath.oneView, .twoView] { try test.add(await TestCapture.record(try await TestCapture.input(path: path))) }
        let report = try await report(TestModels())
        let outputs = try rows("outputs", report)
        #expect(outputs.count == 6)
        #expect(outputs.allSatisfy { $0["largest_difference"] as? Double == 0 && $0["mean_difference"] as? Double == 0 })
        // Every score of each photo, and every distance.
        let (photo, scores) = (TestCapture.size.count, TestCapture.size.count * FoodList.classCount)
        #expect(outputs.map { $0["values"] as? Int }.sorted { $0 ?? 0 < $1 ?? 0 } == [photo, photo, photo, photo, scores, 2 * scores])
        #expect(try rows("totals", report).map { $0["difference"] as? Double } == [0, 0])
        #expect(try rows("carbohydrate", report) as NSArray == [["captures": 2, "largest_difference": 0, "mean_difference": 0]])
        let models = try rows("models", report)
        #expect(models.map { $0["model"] as? String } == ["segmenter", "reconstruction", "depth_completion"])
        #expect(models.allSatisfy { $0["captures"] as? Int == 2 && $0["compute_units"] as? String == "cpu" })
        #expect(report["skipped"] as? NSDictionary == [
            "not in the corpus": 0, "missing bundle": 0, "not replayable": 0, "output of a model that is not the build's": 0,
            "no output on the Mac to compare": 0,
        ])
    }

    @Test func aChangedOutputGivesItsLargestAndMeanDifferenceForEachCaptureAndOverAll() async throws {
        let first = await TestCapture.record(try await TestCapture.input())
        let second = await TestCapture.record(try await TestCapture.input(), models: TestModels(reconstructionModel: TestReconstruction(shift: 3)))
        for record in [first, second] { try test.add(record) }
        // One score and one distance of each photo differ, the distance by less than what was recorded.
        let report = try await report(TestModels(segmenterModel: TestSegmenter(shift: 0.5), reconstructionModel: TestReconstruction(shift: -5)))
        func figures(_ model: String, _ record: AttemptRecord) throws -> (Double?, Double?) {
            let row = try #require(try rows("outputs", report).first { $0["attempt"] as? String == record.input.attempt.uuidString && $0["model"] as? String == model })
            return (row["largest_difference"] as? Double, row["mean_difference"] as? Double)
        }
        let (scores, distances) = (Double(TestCapture.size.count * FoodList.classCount), Double(TestCapture.size.count))
        func near(_ figures: (Double?, Double?), _ largest: Double, of count: Double) -> Bool {
            abs((figures.0 ?? .nan) - largest) < 1e-3 && abs((figures.1 ?? .nan) - largest / count) < 1e-6
        }
        #expect(try near(figures("segmenter", first), 0.5, of: scores) && near(figures("segmenter", second), 0.5, of: scores))
        #expect(try near(figures("reconstruction", first), 5, of: distances) && near(figures("reconstruction", second), 8, of: distances))
        #expect(try near(figures("depth_completion", first), 0, of: distances))
        let overall = try #require(try rows("models", report).first { $0["model"] as? String == "reconstruction" })
        #expect(near((overall["largest_difference"] as? Double, overall["mean_difference"] as? Double), 8, of: 8 / (13 / (2 * distances))))
        #expect(overall["version"] as? String == "rec-1" && overall["values"] as? Int == Int(2 * distances))
    }

    /// The disc of another size on the Mac: other scores, and another total.
    @Test func theTotalsDifferByWhatTheOutputsGive() async throws {
        struct Taller: DepthCompletionModel {
            let identity = ModelIdentity(source: .bundled, version: "pda-1")
            func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
                let made = try await StubDepthCompletion().complete(photo: photo, lens: lens, depth: depth)
                return DepthImage(size: made.size, lens: lens, millimetres: made.distances.map { $0 < 345 ? $0 - 10 : $0 })
            }
        }
        let input = try await TestCapture.input(userOrder: [.fused])
        let record = await TestCapture.record(input)
        try test.add(record)
        let report = try await report(TestModels(depthCompletionModel: Taller()))
        let total = try #require(try rows("totals", report).first)
        let (now, phone) = (try #require(total["carbohydrate"] as? Double), try #require(total["recorded_carbohydrate"] as? Double))
        #expect(phone == record.outcome.carbohydrate && now > phone * 1.1)
        #expect(total["difference"] as? Double == now - phone)
        let overall = try #require(try rows("carbohydrate", report).first)
        #expect(overall["captures"] as? Int == 1 && overall["largest_difference"] as? Double == now - phone)
    }

    /// The build has a new segmenter and no reconstruction, and the capture used a Mac's completion.
    @Test func onlyTheModelsTheBuildStillHasAreCompared() async throws {
        let host = TestCompletion(identity: ModelIdentity(source: .host, version: "pda-1"))
        let mixed = await TestCapture.record(try await TestCapture.input(), models: TestModels(depthCompletionModel: host))
        let failed = await TestCapture.record(try await TestCapture.input(), models: TestModels(segmenterModel: TestSegmenter(fails: true)))
        for record in [mixed, failed] { try test.add(record) }
        try test.add(await TestCapture.record(try await TestCapture.input())) { _ in }
        let same = TestModels(reconstructionModel: nil, depthCompletionModel: TestCompletion(shift: 9))
        let some = try await report(same)
        #expect(try rows("outputs", some).map { $0["model"] as? String } == ["segmenter"])
        // The recorded outputs stay in use for the rest, so the total is as it was.
        #expect(try rows("totals", some).map { $0["difference"] as? Double } == [0])
        let skipped = try #require(some["skipped"] as? [String: Int])
        #expect(skipped["output of a model that is not the build's"] == 2 && skipped["missing bundle"] == 1 && skipped["not replayable"] == 1)

        let newer = TestModels(
            segmenterModel: TestSegmenter(identity: ModelIdentity(source: .bundled, version: "seg-2"), fails: true), reconstructionModel: nil,
            depthCompletionModel: nil
        )
        let none = try await report(newer, [mixed.input.attempt])
        #expect(try rows("outputs", none).isEmpty && rows("totals", none).isEmpty && rows("models", none).isEmpty)
        #expect((none["skipped"] as? [String: Int])?["output of a model that is not the build's"] == 3)
        #expect(try rows("carbohydrate", none) as NSArray == [["captures": 0, "largest_difference": NSNull(), "mean_difference": NSNull()]])
    }

    /// The Mac's segmenter finds no food, so no shape model has an output there.
    @Test func anOutputTheMacDoesNotGiveIsCounted() async throws {
        try test.add(await TestCapture.record(try await TestCapture.input()))
        let report = try await report(TestModels(segmenterModel: TestSegmenter(food: FoodList.background)))
        #expect(try rows("outputs", report).map { $0["model"] as? String } == ["segmenter"])
        #expect((report["skipped"] as? [String: Int])?["no output on the Mac to compare"] == 2)
        #expect(try rows("totals", report).first?["carbohydrate"] is NSNull)
    }

    /// The tests' models are no files, so none is loaded on the units named.
    @Test func eachModelIsNamedWithTheUnitsTheAppRunsItOn() async throws {
        try test.add(await TestCapture.record(try await TestCapture.input()))
        let report = try await Parity(models: TestModels().given).report([], in: test.corpus)
        let models = try rows("models", try #require(JSONSerialization.jsonObject(with: report.json()) as? [String: Any]))
        #expect(models.map { $0["compute_units"] as? String } == ["all", "all", "cpu"])
    }

    /// From the files of a build's folder, whichever it has.
    @Test func theModelsAreThoseOfTheBuild() async throws {
        let empty = try await Parity(resources: folder.url, compiledIn: folder.url, units: .cpuOnly)
        #expect(empty.models.segmenter == nil && empty.models.reconstruction == nil && empty.models.depthCompletion == nil)
        try Data("no model".utf8).write(to: folder.url.appending(path: "Segmenter.mlpackage"))
        await #expect(throws: Refusal.self) { try await Parity(resources: folder.url, compiledIn: folder.url, units: .cpuOnly) }
    }
}
