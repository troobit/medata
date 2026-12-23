import ArgumentParser
import Foundation
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// `medata compare`: a candidate and the incumbent on the same weighed captures (training section 6, 16.8).
struct CompareTests {
    private let folder: TemporaryFolder
    private let test: TestCorpus

    init() throws {
        folder = try TemporaryFolder()
        test = try TestCorpus()
    }

    /// A capture weighed at what the phone estimated, and `more` grams.
    @discardableResult
    private func add(
        path: CapturePath = .oneView, hasDepth: Bool = true, userOrder: [MethodName]? = nil, models: TestModels = TestModels(), more: Double = 0,
        use: CaptureUse? = nil, hasBundle: Bool = true, on side: CalibrationSplit = .score
    ) async throws -> AttemptRecord {
        let input = try await TestCapture.input(TestFoods.attempt(on: side), path: path, hasDepth: hasDepth, userOrder: userOrder)
        let record = await TestCapture.record(input, models: models)
        let total = try #require(try record.estimate.totals.carbohydrate)
        try test.add(record, weighed: TestFoods.weighed(input.attempt, carbohydrate: total + more), use: use, hasBundle: hasBundle)
        return record
    }

    /// As the command makes a side: nothing the phone recorded is used.
    private func side(_ models: TestModels = TestModels(), _ database: FoodDatabase = TestCapture.database()) -> Replay {
        Replay(models: .success(models.given), foodDatabase: database, usesRecorded: false)
    }

    private func verdict(_ report: Report) throws -> [String: Any] {
        let rows = try report.rows("verdict")
        #expect(rows.count == 1)
        return try #require(rows.first)
    }

    // MARK: the verdict

    @Test func theCandidateIsWorseWhereItsMeanErrorIsGreater() async throws {
        let totals = try [try await add(), try await add(path: .twoView)].map { try #require(try $0.estimate.totals.carbohydrate) }
        let report = try await Comparison(candidate: side(TestModels(), TestCapture.database(carbohydrate: 60)), incumbent: side()).report(in: test.corpus)
        let verdict = try verdict(report)
        #expect(verdict["verdict"] as? String == "worse" && verdict["captures"] as? Int == 2)
        #expect(try abs(#require(verdict["candidate_error"] as? Double) - totals.reduce(0, +) / 2) < 0.02 && #require(verdict["incumbent_error"] as? Double) < 0.02)
        #expect(verdict["difference"] as? Double == (verdict["candidate_error"] as! Double) - (verdict["incumbent_error"] as! Double))
        #expect(report.text.hasSuffix("\n\n\(Report.weighedByChoice)"))
    }

    /// The same error is not greater, and nor is a smaller one.
    @Test(arguments: [30, 60] as [Double]) func theCandidateIsNotWorseWhereItIsNoGreater(incumbent carbohydrate: Double) async throws {
        for _ in 0..<2 { try await add() }
        let report = try await Comparison(candidate: side(), incumbent: side(TestModels(), TestCapture.database(carbohydrate: carbohydrate))).report(in: test.corpus)
        #expect(try verdict(report)["verdict"] as? String == "not worse")
    }

    /// Three captures weighed, and a candidate that finds the food of only one.
    @Test func belowTwoCapturesBothSidesEstimatedNothingIsMeasured() async throws {
        let none = try await Comparison(candidate: side(), incumbent: side()).report(in: test.corpus)
        #expect(try verdict(none)["verdict"] as? String == "not measured" && verdict(none)["captures"] as? Int == 0)
        #expect(none.skipped.count == 7)

        for hasDepth in [true, false, false] { try await add(hasDepth: hasDepth, models: TestModels(reconstructionModel: TestReconstruction(scaleThreshold: 0))) }
        let bare = TestModels(reconstructionModel: nil)
        let report = try await Comparison(candidate: side(bare), incumbent: side(TestModels(reconstructionModel: TestReconstruction(scaleThreshold: 0)))).report(in: test.corpus)
        let verdict = try verdict(report)
        #expect(verdict["verdict"] as? String == "not measured" && verdict["captures"] as? Int == 1 && verdict["candidate_error"] is NSNull)
        // The incumbent's own figures still rest on all three, and the candidate's refusals count against it.
        let captures = try report.rows("captures")
        #expect(captures.compactMap { $0["status"] as? String }.sorted() == ["no estimate", "no estimate", "scored"])
        #expect(captures.compactMap { $0["reason"] as? String } == ["candidate: noSurface", "candidate: noSurface"])
        func figure(_ method: String, _ name: String) throws -> [String: Any]? {
            try report.rows("figures").first { $0["method"] as? String == method && $0["figure"] as? String == name }
        }
        let own = try #require(try figure("own", "meals"))
        #expect(own["incumbent"] as? Int == 3 && own["candidate"] is NSNull && own["difference"] is NSNull)
        let depth = try #require(try figure("depth", "completion_rate"))
        #expect(depth["candidate"] as? Double == 1.0 / 3 && depth["incumbent"] as? Double == 1.0 / 3 && depth["difference"] as? Double == 0)
    }

    /// 6.2 over the estimate each side shows: by the method its own order and models choose.
    @Test func theErrorsComparedAreThoseOfTheChosenMethod() async throws {
        for _ in 0..<2 { try await add(userOrder: [.scaled, .depth]) }
        let candidate = side(TestModels(reconstructionModel: nil))
        let report = try await Comparison(candidate: candidate, incumbent: side()).report(in: test.corpus)
        let errors = try verdict(report)
        func mean(_ method: String, _ side: String) throws -> Double? {
            try report.rows("figures").first { $0["method"] as? String == method && $0["figure"] as? String == "mean_absolute_error" }?[side] as? Double
        }
        #expect(try errors["candidate_error"] as? Double == mean("depth", "candidate") && errors["incumbent_error"] as? Double == mean("scaled", "incumbent"))
        #expect(try mean("depth", "candidate") != mean("scaled", "incumbent"))
    }

    // MARK: figures

    @Test func everyFigureIsGivenForBothSidesWithTheDifference() async throws {
        for (path, more) in [(CapturePath.oneView, 4), (.oneView, -12), (.twoView, 2), (.twoView, 30)] as [(CapturePath, Double)] { try await add(path: path, more: more) }
        let report = try await Comparison(candidate: side(TestModels(), TestCapture.database(factor: 1.2)), incumbent: side()).report(in: test.corpus)
        let rows = try report.rows("figures")
        #expect(Set(rows.map { "\($0["path"]!) \($0["method"]!)" }).count == 8)
        #expect(rows.count == 8 * BenchmarkFigures.columns.count)
        #expect(rows.prefix(9).map { $0["figure"] as? String } == BenchmarkFigures.columns)
        for row in rows {
            let (candidate, incumbent) = (try #require(row["candidate"] as? Double), try #require(row["incumbent"] as? Double))
            #expect(try abs(#require(row["difference"] as? Double) - (candidate - incumbent)) < 1e-9)
        }
        // The factor of `depth` alone has changed.
        let changed = rows.filter { $0["figure"] as? String == "mean_absolute_error" && ($0["difference"] as? Double).map(abs) ?? 0 > 0.01 }
        #expect(Set(changed.compactMap { $0["method"] as? String }) == ["depth"])
        let tiers = try report.rows("tiers")
        #expect(!tiers.isEmpty && Set(tiers.compactMap { $0["figure"] as? String }) == Set(TierFigures.columns))
    }

    @Test func theSameCapturesAreLeftOutAsByTheBenchmark() async throws {
        let stub = TestModels(segmenterModel: TestSegmenter(identity: ModelIdentity(source: .stub, version: "stub")))
        let (fit, stubbed, training) = (try await add(on: .fit), try await add(models: stub), try await add(use: .training))
        let (gone, scored) = (try await add(hasBundle: false), try await add())
        let report = try await Comparison(candidate: side(), incumbent: side()).report(in: test.corpus)
        #expect(try [fit, stubbed, training, gone, scored].map { try report.status(of: $0.input.attempt) } == [
            "fit side", "stub model", "used for training", "missing bundle", "scored",
        ])
        #expect(report.skips == ["stub model": 1, "used for training": 1, "missing bundle": 1])
    }

    // MARK: what is compared

    /// 16.8: each kind of candidate alone changes the figures it can change.
    @Test(arguments: ["segmenter", "reconstruction", "depth completion"])
    func aCandidateModelIsRunAndSoIsTheIncumbent(_ kind: String) async throws {
        // The phone's outputs are of the same versions and are not used.
        for _ in 0..<2 {
            try await add(models: TestModels(
                segmenterModel: TestSegmenter(food: 1), reconstructionModel: TestReconstruction(scale: 0.3), depthCompletionModel: TestCompletion(shift: 9)
            ))
        }
        struct Taller: DepthCompletionModel {
            let identity = ModelIdentity(source: .bundled, version: "pda-1")
            func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
                let made = try await StubDepthCompletion().complete(photo: photo, lens: lens, depth: depth)
                return DepthImage(size: made.size, lens: lens, millimetres: made.distances.map { $0 < 345 ? $0 - 10 : $0 })
            }
        }
        var models = TestModels()
        switch kind {
        case "segmenter": models.segmenterModel = TestSegmenter(food: FoodList.unknownFood)
        case "reconstruction": models.reconstructionModel = TestReconstruction(scale: 0.5)
        default: models.depthCompletionModel = Taller()
        }
        let report = try await Comparison(candidate: side(models), incumbent: side()).report(in: test.corpus)
        let errors = Dictionary(uniqueKeysWithValues: try report.rows("figures").filter { $0["figure"] as? String == "mean_absolute_error" }.map {
            ($0["method"] as! String, $0["difference"] as? Double)
        })
        switch kind {
        case "segmenter":
            #expect(try verdict(report)["verdict"] as? String == "not measured")
            #expect(try report.rows("captures").allSatisfy { $0["reason"] as? String == "candidate: no carbohydrate total" })
        case "reconstruction":
            #expect(abs(try #require(errors["own"] ?? nil)) > 0.1 && errors["depth"] == 0 && errors["fused"] == 0)
        default:
            #expect(abs(try #require(errors["fused"] ?? nil)) > 0.1 && errors["depth"] == 0 && errors["own"] == 0)
        }
    }

    /// The five kinds of candidate as the command takes them; what is not given is the incumbent's, and that the build's.
    @Test func theSidesAreMadeFromTheFilesGivenAndTheBuilds() async throws {
        let resources = folder.url.appending(path: "Resources")
        try TestModelFile.package(try TestModelFile.segmenter(version: "built", in: folder.url), as: resources.appending(path: "Segmenter.mlpackage"))
        try TestCapture.database(carbohydrate: 20).encoded().write(to: resources.appending(path: "FoodDatabase.json"))
        let other = try TestModelFile.segmenter(version: "other", in: folder.url)
        let database = folder.url.appending(path: "candidate.json")
        try TestCapture.database(carbohydrate: 60).encoded().write(to: database)
        let calibration = try TestCalibration.file([("white_rice", "depth", 0.5)], in: folder.url)

        func sides(_ arguments: [String]) async throws -> (candidate: (String?, FoodDatabase?), incumbent: (String?, FoodDatabase?)) {
            try await CompareOptions.parse(arguments).withComparison(resources: resources, units: .cpuOnly) { comparison in
                #expect(!comparison.candidate.usesRecorded && !comparison.incumbent.usesRecorded)
                func side(_ replay: Replay) throws -> (String?, FoodDatabase?) { (try replay.models.get().segmenter?.identity.version, replay.foodDatabase) }
                return (try side(comparison.candidate), try side(comparison.incumbent))
            }
        }
        func rice(_ database: FoodDatabase?) -> (Double?, Double?) {
            let food = database?.food("white_rice")
            return (food?.carbohydrate.value, food?.calibration["depth"]?.factor)
        }

        let segmenter = try await sides(["--candidate-segmenter", other.path()])
        #expect(segmenter.candidate.0 == "other" && segmenter.incumbent.0 == "built" && segmenter.candidate.1 == segmenter.incumbent.1)
        #expect(rice(segmenter.incumbent.1) == (20, 1.5))
        let data = try await sides(["--candidate-food-database", database.path(), "--incumbent-calibration", calibration.path()])
        #expect(data.candidate.0 == "built" && rice(data.candidate.1) == (60, 1.5) && rice(data.incumbent.1) == (20, 0.5))
        let factors = try await sides(["--candidate-calibration", calibration.path(), "--incumbent-food-database", database.path(), "--incumbent-segmenter", other.path()])
        #expect(factors.candidate.0 == "other" && factors.incumbent.0 == "other")
        #expect(rice(factors.candidate.1) == (60, 0.5) && rice(factors.incumbent.1) == (60, 1.5))
        // The shape models are given as the segmenter is.
        for option in ["--candidate-reconstruction", "--candidate-depth-completion", "--incumbent-reconstruction", "--incumbent-depth-completion"] {
            await #expect(throws: Refusal.self) {
                try await CompareOptions.parse([option, folder.url.appending(path: "none.mlpackage").path()]).withComparison(resources: resources, units: .cpuOnly) {
                    _ = try $0.candidate.models.get()
                }
            }
        }
    }

    /// 6.3: a command that throws ends with another status than 0.
    @Test(arguments: [(60, 2, "worse"), (30, 2, "not worse"), (60, 1, "not measured")] as [(Double, Int, String)])
    func everyVerdictEndsWithStatusNought(candidate carbohydrate: Double, captures: Int, verdict: String) async throws {
        for _ in 0..<captures { try await add() }
        let resources = folder.url.appending(path: "Resources")
        try TestModelFile.package(try TestModelFile.segmenter(version: "built", in: folder.url), as: resources.appending(path: "Segmenter.mlpackage"))
        try TestCapture.database().encoded().write(to: resources.appending(path: "FoodDatabase.json"))
        let (database, out) = (folder.url.appending(path: "candidate.json"), folder.url.appending(path: "out.json"))
        try TestCapture.database(carbohydrate: carbohydrate).encoded().write(to: database)
        let command = try #require(try Medata.parseAsRoot([
            "compare", "--candidate-food-database", database.path(), "--corpus", test.corpus.folder.path(), "--out", out.path(),
        ]) as? CompareCommand)
        try await command.run(resources: resources, units: .cpuOnly)
        let report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: out)) as? [String: Any])
        #expect((report["verdict"] as? [[String: Any]])?.first?["verdict"] as? String == verdict)
        #expect(report["statement"] as? String == Report.weighedByChoice)
    }
}
