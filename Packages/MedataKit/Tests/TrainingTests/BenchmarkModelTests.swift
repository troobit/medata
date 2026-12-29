import Dispatch
import Foundation
import Testing
@testable import Estimation
@testable import Training

/// What the Benchmark page is given, read from the app's own tables (training 1.5, 7.6, 14.1 to
/// 14.10, 17.5). By `depth` a meal of `TestAttempt` is estimated at 48 g. A report that never comes
/// ends its test at the time limit.
@Suite(.timeLimit(.minutes(1)))
struct BenchmarkModelTests {
    private let database: TrainingDatabase
    private let model: BenchmarkModel

    init() throws {
        database = try TrainingDatabase()
        model = BenchmarkModel(storage: database.storage)
    }

    /// Records a meal and its attempt as the app does.
    /// - `truth`: its weighed carbohydrate; nothing for a meal that was not weighed.
    @discardableResult
    private func record(
        _ side: CalibrationSplit = .score, path: CapturePath = .oneView, source: ModelSource = .bundled, chosen: MethodName = .depth,
        weighed truth: Double?, partial: Bool = false, minutes: Double = 0
    ) async throws -> UUID {
        let id = TestFoods.attempt(on: side)
        var attempt = TestAttempt.record(id, sources: [source, .bundled, .bundled])
        attempt.input.path = path
        attempt.input.top.takenAt += minutes * 60
        var estimate = TestAttempt.estimate(chosen: chosen)
        estimate.path = path
        estimate.models[0].identity.source = source
        attempt.outcome = .estimate(estimate)

        var weighed = truth.map { TestFoods.weighed(id, carbohydrate: $0) }
        if partial { weighed?.foods.append(WeighedRecord.Food(food: "peas", grams: nil, carbohydrate: nil)) }
        let entry = EstimationLogEntry(attempt: attempt, remote: nil, bundle: .off)
        try await database.recorder.recordMeal(
            MealDraft(estimate: estimate, input: attempt.input),
            extras: MealExtras(storage: database.storage).writing(attempt: id, entry: entry, weighed: weighed)
        )
        return id
    }

    /// An attempt the log keeps and no meal was recorded from.
    private func log(_ outcome: ((Estimate) -> EstimateOutcome)? = nil) throws {
        var attempt = TestAttempt.record(outcome: outcome)
        attempt.input.path = .oneView
        try database.write { try database.entries.insert(EstimationLogEntry(attempt: attempt, remote: nil, bundle: .off), in: $0) }
    }

    private func report() async throws -> BenchmarkReport {
        for try await report in model.observe() { return report }
        throw CancellationError()
    }

    private func figures(_ method: String, _ path: CapturePath = .oneView, in report: BenchmarkReport) throws -> BenchmarkFigures {
        try #require(report.figures.first { $0.key == BenchmarkKey(path: path, method: method) })
    }

    // MARK: what is scored

    @Test func eachMealIsScoredOnceForEveryMethodAndListedOnceByItsChosenOne() async throws {
        let older = try await record(weighed: 40)
        let newer = try await record(chosen: .fused, weighed: 44, minutes: 5)
        let twoView = try await record(path: .twoView, weighed: 50, minutes: 2)
        let report = try await report()

        // The blend was chosen for no meal, and has its group for the attempts that could have chosen it (14.3).
        let methods = ["depth", "fused", "own", "depth+fused"]
        #expect(report.figures.map(\.key) == [CapturePath.oneView, .twoView].flatMap { path in methods.map { BenchmarkKey(path: path, method: $0) } })
        #expect(report.figures.map(\.count) == [2, 2, 2, 0, 1, 1, 1, 0])
        let depth = try figures("depth", in: report)
        #expect(depth.count == 2 && depth.chosenCount == 1)
        // 48 g against 40 and 44.
        #expect(depth.meanAbsoluteError.map { abs($0 - 6) < 1e-6 } == true)
        // One scored meal: a count and no error (14.4).
        let other = try figures("depth", .twoView, in: report)
        #expect(other.count == 1 && other.meanAbsoluteError == nil && other.withinTenGrams == nil)

        // The list is newest first, across the paths (14.6).
        #expect(report.meals.map(\.attempt) == [newer, twoView, older])
        #expect(report.meals.map(\.key.method) == ["fused", "depth", "depth"])
        #expect(report.meals.map(\.truth) == [44, 50, 40])
        #expect(report.meals.allSatisfy { $0.isChosen })
        #expect(report.meals.last.map { abs($0.estimate - 48) < 1e-6 && $0.time == TestAttempt.takenAt } == true)
    }

    /// The page's figures are the ones `medata benchmark` works out from the same meals and attempts.
    @Test func theFiguresAreThoseOfTheSharedArithmetic() async throws {
        var meals: [ScoredMeal] = []
        for (truth, minutes) in [(40.0, 0.0), (55, 1), (0, 2)] {
            let id = try await record(weighed: truth, minutes: minutes)
            let estimate = try #require(try database.meals.meal(id)?.estimate)
            meals += ScoredMeal.rows(
                attempt: id, time: TestAttempt.takenAt + minutes * 60, estimate: estimate, weighed: TestFoods.weighed(id, carbohydrate: truth)
            )
        }
        let report = try await report()
        let attempts = Array(repeating: AttemptOutcome(path: .oneView, modelsBundled: true, result: .estimate, choosable: ["depth", "fused", "depth+fused"]), count: 3)

        // The meals reach the arithmetic newest first, which a sum in floating point can show.
        #expect(report.figures.map(\.key) == benchmark(meals: meals, attempts: attempts).map(\.key))
        for (shown, expected) in zip(report.figures, benchmark(meals: meals, attempts: attempts)) {
            #expect(shown.count == expected.count && shown.chosenCount == expected.chosenCount && shown.percentageCount == expected.percentageCount)
            #expect(near(shown.meanAbsoluteError, expected.meanAbsoluteError) && near(shown.interval, expected.interval))
            #expect(near(shown.meanAbsolutePercentageError, expected.meanAbsolutePercentageError))
            #expect(shown.withinTenGrams == expected.withinTenGrams)
            #expect(shown.completionRate == expected.completionRate && shown.attempts == expected.attempts)
        }
        // A meal weighed at 0 g is out of the percentage alone (14.5).
        let depth = try figures("depth", in: report)
        #expect(depth.count == 3 && depth.percentageCount == 2)
        #expect(report.tiers.map(\.tier) == [.moderate] && report.tiers.map(\.count) == [3])
        #expect(near(report.tiers.first?.meanAbsoluteError, depth.meanAbsoluteError))
    }

    private func near(_ value: Double?, _ expected: Double?) -> Bool {
        switch (value, expected) {
        case (nil, nil): true
        case (let value?, let expected?): abs(value - expected) < 1e-9
        default: false
        }
    }

    /// 1.5 and 17.5: neither the meal nor its attempt is in any figure.
    @Test(arguments: [ModelSource.stub, .host])
    func aMealEstimatedWithAModelThatIsNotBundledChangesNoFigure(source: ModelSource) async throws {
        try await record(weighed: 40)
        try await record(weighed: 45, minutes: 1)
        let before = try await report()

        try await record(source: source, weighed: 200, minutes: 2)
        let after = try await report()

        #expect(after.figures == before.figures)
        #expect(after.tiers == before.tiers)
        #expect(after.meals == before.meals)
        #expect(try figures("depth", in: after).attempts == 2)
        #expect(after.complete == 3 && after.fit == 0)
    }

    /// 7.6 and 14.3: a meal on the fit side is in no accuracy figure. Its attempt is one of the
    /// path's, so it counts in the completion rate.
    @Test func aMealOnTheFitSideIsNotScoredAndItsAttemptCountsInTheCompletionRate() async throws {
        try await record(weighed: 40)
        try await record(weighed: 45, minutes: 1)
        try log { .refused(.noScale, partial: $0) }
        let before = try await report()
        #expect(try figures("depth", in: before).completionRate == 2.0 / 3)

        try await record(.fit, weighed: 200, minutes: 2)
        let after = try await report()

        for figures in before.figures {
            let shown = try self.figures(figures.key.method, in: after)
            #expect(shown.count == figures.count && shown.meanAbsoluteError == figures.meanAbsoluteError && shown.interval == figures.interval)
            #expect(shown.meanAbsolutePercentageError == figures.meanAbsolutePercentageError && shown.withinTenGrams == figures.withinTenGrams)
        }
        #expect(after.tiers == before.tiers)
        #expect(after.meals == before.meals)
        let depth = try figures("depth", in: after)
        #expect(depth.attempts == 4 && depth.completionRate == 0.75)
        #expect(after.complete == 3 && after.fit == 1)
    }

    @Test(arguments: [CalibrationSplit.score, .fit])
    func aPartialRecordIsCountedAndNotScoredWhateverItsSide(side: CalibrationSplit) async throws {
        try await record(weighed: 40)
        let before = try await report()
        #expect(before.partial == 0)

        try await record(side, weighed: 200, partial: true, minutes: 1)
        let after = try await report()

        #expect(after.partial == 1)
        #expect(after.complete == 1 && after.fit == 0)
        #expect(after.meals == before.meals)
        #expect(after.tiers == before.tiers)
        #expect(after.figures.map(\.count) == before.figures.map(\.count))
    }

    @Test func aMealThatWasNotWeighedIsInNoCountAndItsAttemptIsInTheCompletionRate() async throws {
        try await record(weighed: 40)
        try await record(weighed: nil, minutes: 1)
        try log()
        let report = try await report()
        #expect(report.complete == 1 && report.partial == 0 && report.meals.count == 1)
        #expect(try figures("depth", in: report).attempts == 3)
    }

    @Test func withNoWeighedRecordThereIsNothingScoredAndNothingCounted() async throws {
        try log()
        let report = try await report()
        #expect(report.complete == 0 && report.fit == 0 && report.partial == 0)
        #expect(report.meals.isEmpty && report.tiers.isEmpty)
    }

    /// What the completion rate reads of the log is what the entry itself gives.
    @Test func theAttemptsAreReadAsTheirEntriesGiveThem() throws {
        let entries = [
            TestAttempt.record(), TestAttempt.record(sources: [.bundled, .host, .bundled]), TestAttempt.record { .refused(.noScale, partial: $0) },
            TestAttempt.record { _ in .failed(kind: "volume", partial: nil) },
        ].map { EstimationLogEntry(attempt: $0, remote: nil, bundle: .off) }
        for entry in entries { try database.write { try database.entries.insert(entry, in: $0) } }

        let read = try database.read { try database.entries.outcomes(in: $0) }
        #expect(read.count == entries.count)
        for entry in entries { #expect(read.contains(AttemptOutcome(entry)), "\(entry.result)") }
    }

    // MARK: following a change (14.8)

    @Test func theReportFollowsAWeighedRecordBeingSavedReplacedAndDeleted() async throws {
        let meal = try await record(weighed: nil)
        var reports = model.observe().makeAsyncIterator()
        #expect(try await reports.next()?.complete == 0)

        try database.write { try database.weighed.save(TestFoods.weighed(meal, carbohydrate: 40), in: $0) }
        let saved = try #require(try await reports.next())
        #expect(saved.complete == 1 && saved.meals.map(\.truth) == [40])

        try database.write { try database.weighed.save(TestFoods.weighed(meal, carbohydrate: 60), in: $0) }
        let replaced = try #require(try await reports.next())
        #expect(replaced.complete == 1 && replaced.meals.map(\.truth) == [60])

        try database.weighed.deleteAll()
        let deleted = try #require(try await reports.next())
        #expect(deleted.complete == 0 && deleted.meals.isEmpty)
    }

    /// The weighed row goes by the cascade from the meal's event.
    @Test func theReportFollowsAMealBeingDeleted() async throws {
        let meal = try await record(weighed: 40)
        var reports = model.observe().makeAsyncIterator()
        #expect(try await reports.next()?.meals.map(\.attempt) == [meal])

        try database.deleteEvent(meal)
        let deleted = try #require(try await reports.next())
        #expect(deleted.complete == 0 && deleted.meals.isEmpty && deleted.figures.isEmpty)
    }

    @Test func theReportFollowsANewAttempt() async throws {
        try await record(weighed: 40)
        var reports = model.observe().makeAsyncIterator()
        #expect(try await reports.next()?.figures.first?.attempts == 1)
        try log()
        #expect(try await reports.next()?.figures.first?.attempts == 2)
    }

    /// The report is read and worked out while the main thread is held.
    @Test @MainActor func nothingOfTheReportNeedsTheMainActor() throws {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            if (try? await report()) != nil { done.signal() }
        }
        #expect(done.wait(timeout: .now() + 30) == .success)
    }
}
