import ArgumentParser
import Foundation
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// `medata scale-threshold`: from which reliability a model's own scale is within 20 % of depth's (training 16.6).
struct ScaleThresholdTests {
    private typealias Sample = ScaleThreshold.Sample

    private let folder: TemporaryFolder
    private let test: TestCorpus

    init() throws {
        folder = try TemporaryFolder()
        test = try TestCorpus()
    }

    // MARK: the rule

    /// The counts of decision Q26, and one fewer capture than each.
    @Test(arguments: [(22, 0, true), (21, 0, false), (38, 1, true), (37, 1, false), (65, 3, true), (64, 3, false), (91, 5, true), (90, 5, false), (30, 30, false)])
    func theBoundOnTheShareOutIsATenthOrLess(captures: Int, out: Int, isGoodEnough: Bool) {
        let samples = (0..<captures).map { Sample(reliability: 0.3 + Double($0) / 1000, ratio: $0 < out ? 1.5 : 1) }
        #expect(ScaleThreshold.isGoodEnough(out: out, of: captures) == isGoodEnough)
        // All of the captures out are the least reliable but one, so the lowest value has them all.
        let mixed = samples.map { Sample(reliability: 0.3 + 0.6 - $0.reliability, ratio: $0.ratio) }
        #expect((ScaleThreshold.threshold(mixed) == mixed.map(\.reliability).min()) == isGoodEnough)
        if out == 0 { #expect(ScaleThreshold.threshold(samples) == (isGoodEnough ? 0.3 : 2)) }
    }

    /// The lowest value whose captures are good enough, though a lower one has more of them.
    @Test func theLowestValueThatQualifiesIsTaken() {
        let unreliable = (0..<4).map { Sample(reliability: 0.2 + Double($0) / 100, ratio: 0.5) }
        let reliable = (0..<22).map { Sample(reliability: 0.6 + Double($0 / 2) / 100, ratio: 1.1) }
        #expect(ScaleThreshold.threshold((reliable + unreliable).shuffled()) == 0.6)
        // One out among the most reliable: 22 at or above no value are then enough.
        #expect(ScaleThreshold.threshold(reliable + unreliable + [Sample(reliability: 0.9, ratio: 2)]) == 2)
        #expect(ScaleThreshold.threshold([]) == 2)
    }

    @Test func aFifthEitherWayIsIn() {
        #expect([0.8, 1.2, 1].allSatisfy { !Sample(reliability: 1, ratio: $0).isOut })
        #expect([0.7999, 1.2001, 0, 3].allSatisfy { Sample(reliability: 1, ratio: $0).isOut })
        // As a capture's volumes give them.
        #expect(!Sample(reliability: 1, ratio: 80 / 100).isOut && !Sample(reliability: 1, ratio: 120 / 100).isOut)
    }

    // MARK: captures

    private static let host = ModelIdentity(source: .host, version: "depth-pro 0123456789ab")

    /// A capture made with a host's model of this scale and reliability.
    @discardableResult
    private func add(
        scale: Float = 0.95, reliability: Double = 0.7, identity: ModelIdentity = host, hasDepth: Bool = true, segmenter: TestSegmenter = TestSegmenter(),
        use: CaptureUse? = nil, hasBundle: Bool = true, time: Date = TestAttempt.takenAt
    ) async throws -> UUID {
        var input = try await TestCapture.input(hasDepth: hasDepth)
        input.top.takenAt = time
        let model = TestReconstruction(identity: identity, scale: scale, reliability: reliability)
        let record = await TestCapture.record(input, models: TestModels(segmenterModel: segmenter, reconstructionModel: model))
        try test.add(record, weighed: nil, use: use, hasBundle: hasBundle)
        return input.attempt
    }

    private func report(_ name: String) async throws -> Report {
        try await ScaleThreshold(of: name, in: test.corpus, data: folder.url, compiledIn: folder.url, units: .cpuOnly).report(on: test.corpus)
    }

    @Test func aCaptureGivesItsReliabilityAndTheRatioOfItsVolumes() async throws {
        let (near, far) = (try await add(scale: 0.95, reliability: 0.7), try await add(scale: 0.7, reliability: 0.2))
        let rows = try await report("depth-pro").rows("captures")
        func row(_ attempt: UUID) throws -> (Double, Double) {
            let row = try #require(rows.first { $0["attempt"] as? String == attempt.uuidString })
            return (try #require(row["reliability"] as? Double), try #require(row["volume_ratio"] as? Double))
        }
        // A pixel of these small photos covers more than a cell of the grid, so the number of cells is the
        // same at either scale and the volumes differ by the height alone, not by the cube.
        #expect(rows.count == 2)
        #expect(try row(near).0 == 0.7 && abs(row(near).1 - 0.95) < 0.005 && row(far).0 == 0.2 && abs(row(far).1 - 0.7) < 0.005)
    }

    @Test func whatIsNoSampleIsLeftOutAndCounted() async throws {
        try await add()
        try await add(use: .training)
        try await add(use: .evaluation)
        try await add(hasDepth: false)
        try await add(hasBundle: false)
        try await add(identity: ModelIdentity(source: .bundled, version: "rec-1"))
        try await add(segmenter: TestSegmenter(identity: ModelIdentity(source: .stub, version: "stub")))
        let damaged = try await add(hasBundle: false)
        try Data("no bundle".utf8).write(to: test.corpus[Corpus.bundle(damaged)])
        let report = try await report("depth-pro")
        #expect(report.skipped.map(\.reason) == [
            "used for training", "stub model", "not made with the model", "missing bundle", "no usable depth", "not replayable", "no volume to compare",
        ])
        #expect(report.skipped.map(\.count) == [1, 1, 1, 1, 1, 1, 0])
        #expect(try report.rows("captures").count == 2)
        let threshold = try report.rows("scale_threshold")
        #expect(threshold as NSArray == [["threshold": 2, "captures": 0, "share": 0]])
    }

    // MARK: the model

    /// The name alone stands for the version the phone last used.
    @Test func aModelHostsModelIsMeasuredOnTheCapturesMadeWithIt() async throws {
        let older = ModelIdentity(source: .host, version: "depth-pro 000000000000")
        try await add(identity: older)
        try await add(identity: ModelIdentity(source: .host, version: "depth-pro-2 1"), time: TestAttempt.takenAt + 99)
        for _ in 0..<2 { try await add(time: TestAttempt.takenAt + 9) }
        let newest = try await report("depth-pro")
        #expect(try newest.rows("captures").count == 2 && newest.rows("model").first?["version"] as? String == Self.host.version)
        #expect(newest.skips == ["not made with the model": 2])
        let named = try await report(older.version)
        #expect(try named.rows("captures").count == 1 && named.rows("model").first?["version"] as? String == older.version)
        await #expect(throws: Refusal.self) { try await report("depth") }
    }

    /// The export of a run by its folder, and of published weights by their id in the data folder. The
    /// phone's captures were made with other models and with none.
    @Test(arguments: [true, false]) func anExportedModelIsRunOnEveryCaptureWithDepth(byFolder: Bool) async throws {
        for index in 0..<23 {
            try await add(scale: 0.5, reliability: 0.1, identity: ModelIdentity(source: .bundled, version: "rec-\(index % 2)"), hasDepth: index > 0)
        }
        let export = folder.url.appending(path: "run-7/export")
        let model = try await TestModelFile.reconstruction(version: "exported", scale: 0.96, reliability: 0.625, in: folder.url)
        try TestModelFile.package(model, as: export.appending(path: "Reconstruction.mlpackage"))
        let report = try await report(byFolder ? folder.url.appending(path: "run-7").path() : "run-7")
        #expect(try report.rows("model").first?["version"] as? String == "exported" && report.skips == ["no usable depth": 1])
        #expect(try report.rows("captures").allSatisfy { abs(($0["volume_ratio"] as? Double ?? 0) - 0.96) < 0.005 })
        // One row, as `shape/export.py` reads it.
        #expect(try report.rows("scale_threshold") as NSArray == [["threshold": 0.625, "captures": 22, "share": 1]])
    }

    @Test func aFileThatIsNoModelEndsTheCommand() async throws {
        let export = folder.url.appending(path: "run-7/export")
        try FileManager.default.createDirectory(at: export, withIntermediateDirectories: true)
        try Data("no model".utf8).write(to: export.appending(path: "Reconstruction.mlpackage"))
        await #expect(throws: Refusal.self) { try await report("run-7") }
    }

    @Test func theCommandWritesTheReportOfTheModelNamed() async throws {
        #expect(throws: (any Error).self) { try Medata.parseAsRoot(["scale-threshold"]) }
        try await add(reliability: 0.7)
        let out = folder.url.appending(path: "threshold.json")
        var command = try #require(try Medata.parseAsRoot([
            "scale-threshold", "--model", Self.host.version, "--corpus", test.corpus.folder.path(), "--out", out.path(),
        ]) as? any AsyncParsableCommand)
        try await command.run()
        let report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: out)) as? [String: Any])
        #expect(report["scale_threshold"] as? [NSDictionary] == [["threshold": 2, "captures": 0, "share": 0]])
    }
}
