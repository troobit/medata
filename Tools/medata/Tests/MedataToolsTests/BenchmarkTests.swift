import ArgumentParser
import Foundation
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// `medata benchmark`: the corpus's weighed captures scored as the phone scores them (training 8.4, 8.5, 8.12, 16.7).
struct BenchmarkTests {
    private let folder: TemporaryFolder
    private let test: TestCorpus

    init() throws {
        folder = try TemporaryFolder()
        test = try TestCorpus()
    }

    private func capture(
        on side: CalibrationSplit = .score, path: CapturePath = .oneView, hasDepth: Bool = true, userOrder: [MethodName]? = nil,
        models: TestModels = TestModels()
    ) async throws -> AttemptRecord {
        let input = try await TestCapture.input(TestFoods.attempt(on: side), path: path, hasDepth: hasDepth, userOrder: userOrder)
        return await TestCapture.record(input, models: models)
    }

    /// The meal of rice weighed at so many grams more carbohydrate than the phone estimated.
    private func weighed(_ record: AttemptRecord, more: Double = 0) throws -> WeighedRecord {
        TestFoods.weighed(record.input.attempt, carbohydrate: try #require(try record.estimate.totals.carbohydrate) + more)
    }

    private func weighed(_ record: AttemptRecord, _ foods: [(String, Int?, Double?)]) -> WeighedRecord {
        WeighedRecord(
            meal: record.input.attempt, enteredAt: TestAttempt.takenAt, databaseEdition: "edition-7",
            foods: foods.map { WeighedRecord.Food(food: $0.0, grams: $0.1, carbohydrate: $0.2) }
        )
    }

    // MARK: skipped

    @Test func eachReasonForLeavingACaptureOutIsCountedAndNamedForTheCapture() async throws {
        let stub = ModelIdentity(source: .stub, version: "stub")
        let (scored, partial, stated, stubbed, training, gone, damaged) = (
            try await capture(), try await capture(), try await capture(),
            try await capture(models: TestModels(reconstructionModel: TestReconstruction(identity: stub))), try await capture(), try await capture(), try await capture()
        )
        try test.add(scored, weighed: weighed(scored, more: 5))
        try test.add(partial, weighed: weighed(partial, [("white_rice", 100, 30), ("chicken", nil, nil)]))
        try test.add(stated, weighed: nil, stated: 40)
        try test.add(stubbed, weighed: weighed(stubbed))
        try test.add(training, weighed: weighed(training), use: .training)
        try test.add(gone, weighed: weighed(gone), hasBundle: false)
        try test.add(damaged, weighed: weighed(damaged), hasBundle: false)
        try Data("no bundle".utf8).write(to: test.corpus[Corpus.bundle(damaged.input.attempt)])
        // Neither weighed nor stated: a meal like any other.
        let plain = try await capture()
        try test.add(plain, weighed: nil)

        let report = try await Replay().accuracyReport(in: test.corpus)
        #expect(report.skipped.map(\.reason) == [
            "partial weighed record", "stated amount only", "stub model", "used for training", "missing bundle", "not replayable",
            "written by a build this medata cannot read",
        ])
        #expect(report.skipped.map(\.count) == [1, 1, 1, 1, 1, 1, 0])
        let expected = [
            (scored, "scored"), (partial, "partial weighed record"), (stated, "stated amount only"), (stubbed, "stub model"),
            (training, "used for training"), (gone, "missing bundle"), (damaged, "not replayable"), (plain, nil),
        ]
        for (record, status) in expected { #expect(try report.status(of: record.input.attempt) == status) }
        #expect(try report.rows("figures").allSatisfy { $0["meals"] as? Int == 1 })
    }

    @Test func withNothingWeighedEveryReasonIsStillPrintedAndSoIsTheStatement() async throws {
        let report = try await Replay().accuracyReport(in: test.corpus)
        #expect(report.skipped.count == 7 && report.skips.isEmpty)
        #expect(report.text.hasSuffix("\n\nMeals were weighed when the developer chose to, not on days fixed in advance."))
        let json = try #require(JSONSerialization.jsonObject(with: report.json()) as? [String: Any])
        #expect(json["statement"] as? String == "Meals were weighed when the developer chose to, not on days fixed in advance.")
        #expect(try report.rows("depth_agreement").map { $0["captures"] as? Int } == [0, 0])
    }

    /// 7.6: its attempt still counts towards the completion rate, as every logged one does.
    @Test func aFitSideCaptureIsNotScored() async throws {
        let (fit, score) = (try await capture(on: .fit), try await capture())
        for record in [fit, score] { try test.add(record, weighed: weighed(record, more: 5)) }
        // Weighed in part at the first pull, so it stays on the fit side when the rest is weighed.
        let late = try await capture()
        try test.add(late, weighed: weighed(late, more: 5))
        try test.execute("UPDATE captures SET split = 'fit' WHERE attempt = '\(late.input.attempt.uuidString)'")
        let report = try await Replay().accuracyReport(in: test.corpus)
        for record in [fit, late] { #expect(try report.status(of: record.input.attempt) == "fit side") }
        #expect(report.skips.isEmpty)
        let depth = try #require(try report.rows("figures").first { $0["method"] as? String == "depth" })
        #expect(depth["meals"] as? Int == 1 && depth["attempts"] as? Int == 3 && depth["completion_rate"] as? Double == 1)
    }

    // MARK: figures

    /// 8.4: the same rows through the phone's functions, over both paths, with a refusal in the log.
    @Test func theFiguresAreThePhonesForTheSameMeals() async throws {
        var (meals, attempts): ([ScoredMeal], [AttemptOutcome]) = ([], [])
        for (path, order, more) in [(CapturePath.oneView, nil, 3), (.oneView, [MethodName.fused], -14), (.twoView, nil, 6), (.twoView, [.scaled], 1)] as [(CapturePath, [MethodName]?, Double)] {
            let record = try await capture(path: path, userOrder: order)
            let truth = try weighed(record, more: more)
            try test.add(record, weighed: truth)
            meals += ScoredMeal.rows(attempt: record.input.attempt, time: record.input.top.takenAt, estimate: try record.estimate, weighed: truth)
            attempts.append(AttemptOutcome(EstimationLogEntry(attempt: record, remote: nil, bundle: .written)))
        }
        let refused = try await capture(models: TestModels(segmenterModel: TestSegmenter(food: FoodList.background)))
        try test.add(refused, weighed: nil)
        attempts.append(AttemptOutcome(EstimationLogEntry(attempt: refused, remote: nil, bundle: .written)))

        let report = try await Replay().accuracyReport(in: test.corpus)
        let expected = benchmark(meals: meals, attempts: attempts)
        #expect(expected.contains { $0.key == BenchmarkKey(path: .oneView, method: "depth") && $0.completionRate == 2.0 / 3 && $0.chosenCount == 1 })
        let rows = try report.rows("figures")
        #expect(rows.count == expected.count && rows.count == 8)
        for (row, figures) in zip(rows, expected) {
            #expect(row["models"] as? String == "bundled" && row["path"] as? String == figures.key.path.rawValue && row["method"] as? String == figures.key.method)
            #expect(row["meals"] as? Int == figures.count && row["chosen_meals"] as? Int == figures.chosenCount)
            #expect(row["mean_absolute_error"] as? Double == figures.meanAbsoluteError && row["interval"] as? Double == figures.interval)
            #expect(row["mean_absolute_percentage_error"] as? Double == figures.meanAbsolutePercentageError)
            #expect(row["percentage_meals"] as? Int == figures.percentageCount && row["within_10_g"] as? Double == figures.withinTenGrams)
            #expect(row["completion_rate"] as? Double == figures.completionRate && row["attempts"] as? Int == figures.attempts)
        }
        let tiers = tierBenchmark(meals: meals)
        #expect(!tiers.isEmpty)
        for (row, figures) in zip(try report.rows("tiers"), tiers) {
            #expect(row["path"] as? String == figures.path.rawValue && row["tier"] as? String == figures.tier.rawValue && row["meals"] as? Int == figures.count)
            #expect(row["mean_absolute_error"] as? Double == figures.meanAbsoluteError && row["within_10_g"] as? Double == figures.withinTenGrams)
        }
        #expect(try report.rows("tiers").count == tiers.count)
    }

    /// 8.4: truth worked out again from the edition in use would hide that edition's error.
    @Test func theTruthStaysWhatTheRecordStoresWhateverFoodDatabaseIsUsed() async throws {
        var total = 0.0
        for _ in 0..<2 {
            let record = try await capture()
            total = try #require(try record.estimate.totals.carbohydrate)
            try test.add(record, weighed: weighed(record))
        }
        func error(_ replay: Replay) async throws -> Double? {
            try await replay.accuracyReport(in: test.corpus).rows("figures").first { $0["method"] as? String == "depth" }?["mean_absolute_error"] as? Double
        }
        #expect(try #require(await error(Replay())) < 0.01)
        // The capture's own factor of 1.5, and twice the carbohydrate.
        #expect(try abs(#require(await error(Replay(foodDatabase: TestCapture.database(carbohydrate: 60)))) - total) < 1e-6)
    }

    /// 17.5: with the models of the phone's own log, and gone from it once the Mac's model is replaced.
    @Test func attemptsOfAModelHostAreAGroupOfTheirOwn() async throws {
        let host = TestModels(reconstructionModel: TestReconstruction(identity: ModelIdentity(source: .host, version: "depth-pro 1")))
        let (own, first, second) = (try await capture(), try await capture(models: host), try await capture(models: host))
        for record in [own, first, second] { try test.add(record, weighed: weighed(record, more: 5)) }
        func meals(_ replay: Replay) async throws -> [String: Int] {
            let rows = try await replay.accuracyReport(in: test.corpus).rows("figures").filter { $0["method"] as? String == "depth" }
            return Dictionary(uniqueKeysWithValues: rows.map { ($0["models"] as! String, $0["meals"] as! Int) })
        }
        #expect(try await meals(Replay()) == ["bundled": 1, "host": 2])
        let host2 = try #require(try await Replay().accuracyReport(in: test.corpus).rows("figures").first { $0["models"] as? String == "host" })
        #expect(host2["attempts"] as? Int == 2 && host2["completion_rate"] as? Double == 1)
        #expect(try await meals(Replay(models: .success(GivenModels(reconstruction: TestReconstruction())))) == ["bundled": 3, "host": 0])
    }

    /// A capture the phone refused has a meal where a remote model supplied the estimate, and a
    /// weighed food the database does not have leaves nothing to score against.
    @Test func aMealWithNoEstimateOrNoTruthIsNamedAndNotScored() async throws {
        let refused = try await capture(models: TestModels(segmenterModel: TestSegmenter(food: FoodList.background)))
        try test.add(refused, weighed: TestFoods.weighed(refused.input.attempt, carbohydrate: 40))
        let unknown = try await capture(models: TestModels(segmenterModel: TestSegmenter(food: FoodList.unknownFood)))
        try test.add(unknown, weighed: TestFoods.weighed(unknown.input.attempt, carbohydrate: 40))
        let untold = try await capture()
        try test.add(untold, weighed: weighed(untold, [("Nan's stew", 250, nil)]))
        let report = try await Replay().accuracyReport(in: test.corpus)
        #expect(try [refused, unknown, untold].map { try report.status(of: $0.input.attempt) } == ["no estimate", "no estimate", "no weighed carbohydrate"])
        #expect(try report.rows("captures").first { $0["attempt"] as? String == refused.input.attempt.uuidString }?["reason"] as? String == "noFood")
        #expect(try report.rows("figures").allSatisfy { $0["meals"] as? Int == 0 } && report.skips.isEmpty)
        // With a segmenter that finds the food there is an estimate, and it is scored.
        let better = GivenModels(segmenter: TestSegmenter(identity: ModelIdentity(source: .bundled, version: "seg-2")))
        let again = try await Replay(models: .success(better)).accuracyReport(in: test.corpus)
        #expect(try [refused, unknown].map { try again.status(of: $0.input.attempt) } == ["scored", "scored"])
    }

    /// The app's form of an entry changes as it is developed, and the corpus keeps the old ones.
    @Test func anEntryThisBuildCannotReadIsCounted() async throws {
        let record = try await capture()
        try test.add(record, weighed: weighed(record))
        try test.execute("UPDATE log_entries SET entry = '{}'")
        let report = try await Replay().accuracyReport(in: test.corpus)
        #expect(report.skips == ["written by a build this medata cannot read": 1])
        #expect(try report.status(of: record.input.attempt) == "scored" && report.rows("figures").allSatisfy { $0["attempts"] as? Int == 0 })
    }

    // MARK: foods missed

    /// A disc of one food with a corner of another, under 5 % of the food area, which the finder merges into it.
    private struct TwoFoods: SegmenterModel {
        let identity = ModelIdentity(source: .bundled, version: "seg-1")
        let foodListVersion = FoodList.version
        let inputSide = TestCapture.size.width
        var food: Int
        var small: Int
        /// Half the second food's side, in pixels.
        var reach = 3

        func scores(for input: LetterboxedImage) async throws -> ClassScores {
            let size = input.content
            let disc = StubDisc(in: size)
            var scores = [Float16](repeating: 0, count: FoodList.classCount * size.count)
            for y in 0..<size.height {
                for x in 0..<size.width {
                    let found = disc.reach(x: x, y: y) > 1 ? FoodList.background : (x - 80).magnitude < reach && (y - 60).magnitude < reach ? small : food
                    scores[found * size.count + y * size.width + x] = 10
                }
            }
            return ClassScores(classes: FoodList.classCount, size: size, photo: input.photo, scores: scores)
        }
    }

    @Test func theFoodsMissedAreNamedByWhyAndTheMostCarbohydrateComesFirst() async throws {
        let (peas, further) = (try #require(FoodList.index(of: "peas")), "Beans, broad, boiled")
        // Rice, with a few peas merged into it. The curry the plate also had was not seen.
        let merged = try await capture(models: TestModels(segmenterModel: TwoFoods(food: 0, small: peas)))
        #expect(merged.modelOutputs?.foods.mergedAwayTop == [peas])
        try test.add(merged, weighed: weighed(merged, [("white_rice", 100, 30), ("peas", 40, 4), ("curry", 200, 25)]))
        // `Unknown food`, which the user called a food the database does not have, on two meals: the
        // second on the fit side and weighed only in part.
        let unknown = TestModels(segmenterModel: TestSegmenter(food: FoodList.unknownFood))
        let stew = [Correction(change: .food(row: 1, to: .named("Nan's stew"), from: .allFoods))]
        let first = try await capture(models: unknown)
        try test.add(first, weighed: weighed(first, [("Nan's stew", 300, nil), ("chicken", 90, 0)]), corrections: stew)
        let second = try await capture(on: .fit, models: unknown)
        try test.add(second, weighed: weighed(second, [("Nan's stew", nil, nil), ("chips", 50, 20)]), corrections: stew)
        // `Unknown food` the user called a food of the list, and one left as it was.
        let named = try await capture(models: unknown)
        try test.add(
            named, weighed: weighed(named, [("chips", 150, 60)]), corrections: [Correction(change: .food(row: 1, to: .listed("chips"), from: .allFoods))]
        )
        let left = try await capture(models: unknown)
        try test.add(left, weighed: weighed(left, [("Unknown food", 80, nil)]))
        // Rice the user changed to a food outside the list, and rice changed to pasta.
        let outside = try await capture()
        try test.add(
            outside, weighed: weighed(outside, [(further, 100, 6)]), corrections: [Correction(change: .food(row: 1, to: .named(further), from: .allFoods))]
        )
        let pasta = try await capture()
        try test.add(
            pasta, weighed: weighed(pasta, [("pasta", 100, 30)]), corrections: [Correction(change: .food(row: 1, to: .listed("pasta"), from: .allFoods))]
        )
        // In no figure and no list: used for training.
        let training = try await capture()
        try test.add(training, weighed: weighed(training, [("beer", 500, 15)]), use: .training)

        let rows = try await Replay().accuracyReport(in: test.corpus).rows("foods_missed")
        let expected: [(String, String, Int, Int?, Double?)] = [
            ("chips", "unknown", 1, 150, 60), ("pasta", "not detected", 1, 100, 30), ("curry", "not detected", 1, 200, 25),
            ("chips", "not detected", 1, 50, 20), (further, "not in the food list", 1, 100, 6), ("peas", "merged", 1, 40, 4),
            ("chicken", "not detected", 1, 90, 0), ("Nan's stew", "unknown", 2, 300, nil), ("Unknown food", "unknown", 1, 80, nil),
        ]
        #expect(rows.count == expected.count)
        for (row, line) in zip(rows, expected) {
            #expect(row["models"] as? String == "bundled" && row["food"] as? String == line.0 && row["missed_as"] as? String == line.1)
            #expect(row["captures"] as? Int == line.2 && row["grams"] as? Int == line.3 && row["carbohydrate"] as? Double == line.4, "\(line.0)")
        }

        // What another segmenter finds is not missed, whatever the phone's own did.
        let better = GivenModels(segmenter: TestSegmenter(identity: ModelIdentity(source: .bundled, version: "seg-2"), food: try #require(FoodList.index(of: "chips"))))
        let again = try await Replay(models: .success(better)).accuracyReport(in: test.corpus).rows("foods_missed")
        #expect(!again.contains { $0["food"] as? String == "chips" || $0["missed_as"] as? String == "unknown" })
    }

    /// A food weighed once is joined to every row of it (estimation 10.19).
    @Test func aFoodOfSeveralRowsIsUnknownOnlyWhereEveryEstimatedRowOfItWas() async throws {
        let models = TestModels(segmenterModel: TwoFoods(food: 0, small: FoodList.unknownFood, reach: 12))
        let unknownIsRice = Correction(change: .food(row: 2, to: .listed("white_rice"), from: .allFoods))
        // Rice, and `Unknown food` that the user called rice.
        let both = try await capture(models: models)
        #expect(try both.estimate.foods.map(\.food) == ["white_rice", nil])
        try test.add(both, weighed: weighed(both, [("white_rice", 100, 30)]), corrections: [unknownIsRice])
        #expect(try await Replay().accuracyReport(in: test.corpus).rows("foods_missed").isEmpty)
        // The rice was paella, so the one estimated row of rice was `Unknown food`; the rice added was not estimated.
        let one = try await capture(models: models)
        try test.add(one, weighed: weighed(one, [("white_rice", 100, 30)]), corrections: [
            Correction(change: .food(row: 1, to: .named("Paella"), from: .allFoods)), unknownIsRice,
            Correction(change: .add(row: 3, food: "white_rice", grams: 50)),
        ])
        let rows = try await Replay().accuracyReport(in: test.corpus).rows("foods_missed")
        #expect(rows.map { $0["food"] as? String } == ["white_rice"] && rows.map { $0["missed_as"] as? String } == ["unknown"])
    }

    // MARK: depth agreement

    @Test func depthAgreementIsOverTheCapturesWithUsableDepth() async throws {
        // Distances at 0.8, 0.95, 1 and 1.12 of the true ones; then no depth, a stub, a training capture and a build with no model.
        for scale in [0.8, 0.95, 1, 1.12] as [Float] {
            try test.add(try await capture(models: TestModels(reconstructionModel: TestReconstruction(scale: scale))), weighed: nil)
        }
        try test.add(try await capture(hasDepth: false), weighed: nil)
        let stub = ModelIdentity(source: .stub, version: "stub")
        try test.add(try await capture(models: TestModels(reconstructionModel: TestReconstruction(identity: stub, scale: 0.5))), weighed: nil)
        try test.add(try await capture(), weighed: nil, use: .training)
        try test.add(try await capture(models: TestModels(reconstructionModel: nil)), weighed: nil)
        let host = ModelIdentity(source: .host, version: "depth-pro 1")
        try test.add(try await capture(models: TestModels(reconstructionModel: TestReconstruction(identity: host, scale: 1.25))), weighed: nil, hasBundle: false)

        let rows = try await Replay().accuracyReport(in: test.corpus).rows("depth_agreement")
        #expect(rows.map { $0["models"] as? String } == ["bundled", "host"])
        #expect(rows.map { $0["captures"] as? Int } == [5, 1] && rows.map { $0["with_factor"] as? Int } == [4, 1])
        let median = (1 / 0.95 + 1) / 2
        #expect(try abs(#require(rows[0]["median_factor"] as? Double) - median) < 1e-3)
        #expect(rows[0]["within_10_percent"] as? Double == 0.5 && rows[1]["within_10_percent"] as? Double == 0)
        #expect(try abs(#require(rows[1]["median_factor"] as? Double) - 0.8) < 1e-3)
    }

    // MARK: the command

    @Test func theCommandTakesTheOptionsOfReplay() async throws {
        for _ in 0..<2 {
            let record = try await capture()
            try test.add(record, weighed: weighed(record))
        }
        let (database, order, out) = (folder.url.appending(path: "d.json"), folder.url.appending(path: "o.json"), folder.url.appending(path: "out.json"))
        try TestCapture.database(carbohydrate: 60).encoded().write(to: database)
        try JSONEncoder().encode(EstimateOrder(version: "o", paths: [.oneView: PathOrder(entries: [.method(.fused)])])).write(to: order)
        var command = try #require(try Medata.parseAsRoot([
            "benchmark", "--food-database", database.path(), "--order", order.path(), "--calibration",
            TestCalibration.file([("white_rice", "fused", 2)], in: folder.url).path(), "--corpus", test.corpus.folder.path(), "--out", out.path(),
        ]) as? any AsyncParsableCommand)
        try await command.run()
        let report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: out)) as? [String: Any])
        let fused = try #require((report["figures"] as? [[String: Any]])?.first { $0["method"] as? String == "fused" })
        #expect(fused["chosen_meals"] as? Int == 2 && (fused["mean_absolute_error"] as? Double ?? 0) > 1)
        #expect(try MedataTools.ReplayOptions.parse(["--segmenter", "s", "--reconstruction", "r", "--depth-completion", "d"]).isEmpty == false)
    }

    /// 8.3: whatever was asked for cannot be done for any capture, and the report still comes.
    @Test func aModelFileThatCannotBeLoadedLeavesEveryCaptureNotReplayable() async throws {
        let record = try await capture()
        try test.add(record, weighed: weighed(record))
        let options = try ReplayOptions.parse(["--segmenter", folder.url.appending(path: "none.mlpackage").path()])
        let report = try await options.withReplay { try await $0.accuracyReport(in: test.corpus) }
        #expect(report.skips == ["not replayable": 1])
        #expect((try report.rows("captures").first?["reason"] as? String)?.hasPrefix("none.mlpackage cannot be loaded") == true)
    }
}
