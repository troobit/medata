import Foundation
import Testing
@testable import Estimation
@testable import Training

/// The arithmetic the phone's Benchmark and `medata benchmark` share (training 1.1, 1.2, 14.1 to 14.5, 14.10).
struct BenchmarkTests {
    private static let depth = BenchmarkKey(path: .oneView, method: "depth")

    private func meal(
        _ estimate: Double, truth: Double, _ key: BenchmarkKey = depth, chosen: Bool = true, tier: Tier? = nil
    ) throws -> ScoredMeal {
        try #require(ScoredMeal(
            attempt: UUID(), time: .now, key: key, estimate: estimate, isChosen: chosen, tier: tier, weighed: TestFoods.weighed(carbohydrate: truth)
        ))
    }

    private func attempt(
        _ path: CapturePath = .oneView, _ result: AttemptResult = .estimate, choosable: [String] = ["depth"], bundled: Bool = true
    ) -> AttemptOutcome {
        AttemptOutcome(path: path, modelsBundled: bundled, result: result, choosable: choosable)
    }

    private func near(_ value: Double?, _ expected: Double?) -> Bool {
        switch (value, expected) {
        case (nil, nil): true
        case (let value?, let expected?): abs(value - expected) < 1e-6
        default: false
        }
    }

    // MARK: each figure (14.2, 14.4, 14.5)

    struct Case: Sendable, CustomStringConvertible {
        var description: String
        /// The estimate and the weighed truth of each meal.
        var meals: [(Double, Double)]
        var error: Double?
        var interval: Double?
        var percentage: Double?
        var percentageCount: Int
        var within: Double?
    }

    static let cases = [
        // Differences 10, 5 and 12: mean 9; squared deviations 1 + 16 + 9 over 2 = 13; 1.96 × √13 ÷ √3.
        Case(
            description: "three meals", meals: [(50, 40), (30, 35), (72, 60)], error: 9, interval: 4.080065359,
            percentage: (0.25 + 1.0 / 7 + 0.2) / 3, percentageCount: 3, within: 2.0 / 3
        ),
        // Differences 8 and 5: mean 6.5; sample standard deviation 1.5 × √2.
        Case(
            description: "a meal weighed at 0 g is out of the percentage and in the rest", meals: [(8, 0), (45, 50)], error: 6.5,
            interval: 2.94, percentage: 0.1, percentageCount: 1, within: 1
        ),
        Case(
            description: "every meal weighed at 0 g", meals: [(4, 0), (4, 0)], error: 4, interval: 0, percentage: nil, percentageCount: 0,
            within: 1
        ),
        Case(
            description: "10 g is within and more is not", meals: [(60, 50), (40, 50), (60.01, 50), (39.99, 50)], error: 10.005,
            interval: 1.96 * 0.01 / 12.0.squareRoot(), percentage: 0.2001, percentageCount: 4, within: 0.5
        ),
        Case(description: "one meal", meals: [(50, 45)], error: nil, interval: nil, percentage: nil, percentageCount: 1, within: nil),
    ]

    @Test(arguments: cases) func eachFigureIsTheOneWorkedByHand(_ expected: Case) throws {
        let meals = try expected.meals.map { try meal($0.0, truth: $0.1) }

        let figures = try #require(benchmark(meals: meals, attempts: []).first)

        #expect(figures.key == Self.depth)
        #expect(figures.count == expected.meals.count)
        #expect(near(figures.meanAbsoluteError, expected.error))
        #expect(near(figures.interval, expected.interval))
        #expect(near(figures.meanAbsolutePercentageError, expected.percentage))
        #expect(figures.percentageCount == expected.percentageCount)
        #expect(near(figures.withinTenGrams, expected.within))
    }

    @Test func nothingGivesNothing() {
        #expect(benchmark(meals: [], attempts: []).isEmpty)
    }

    // MARK: groups (14.2)

    @Test func eachPathAndMethodIsAGroupOfItsOwnAndNothingIsPooled() throws {
        let fused = BenchmarkKey(path: .oneView, method: "fused")
        let twoViewDepth = BenchmarkKey(path: .twoView, method: "depth")
        let blend = BenchmarkKey(path: .oneView, method: "depth+fused")
        let figures = benchmark(
            meals: [
                try meal(41, truth: 40, twoViewDepth), try meal(42, truth: 40, twoViewDepth), try meal(50, truth: 40, blend, chosen: false),
                try meal(44, truth: 40, fused, chosen: false), try meal(46, truth: 40, fused), try meal(48, truth: 40),
                try meal(50, truth: 40),
            ],
            attempts: []
        )

        // By path, then in the default order of the methods, then by name.
        #expect(figures.map(\.key) == [Self.depth, fused, blend, twoViewDepth])
        #expect(figures.map(\.count) == [2, 2, 1, 2])
        #expect(figures.map(\.meanAbsoluteError) == [9, 5, nil, 1.5])
        // How many of the meals had the method as their chosen one.
        #expect(figures.map(\.chosenCount) == [2, 1, 0, 2])
    }

    // MARK: completion (14.3)

    @Test func completionIsTheShareOfTheBundledAttemptsOnThePathInWhichTheMethodCouldBeChosen() throws {
        let figures = benchmark(
            meals: [try meal(41, truth: 40)],
            attempts: [
                attempt(choosable: ["depth", "fused"]), attempt(choosable: ["depth"]), attempt(choosable: []), attempt(.oneView, .error, choosable: []),
                attempt(choosable: ["depth"], bundled: false), attempt(.twoView, choosable: ["depth"]),
            ]
        )

        let oneView = try #require(figures.first { $0.key == Self.depth })
        #expect(oneView.attempts == 4)
        #expect(oneView.completionRate == 0.5)
        // A method with no scored meal has its completion rate all the same.
        let fused = try #require(figures.first { $0.key.method == "fused" })
        #expect(fused.count == 0 && fused.meanAbsoluteError == nil)
        #expect(fused.completionRate == 0.25 && fused.attempts == 4)
        let twoView = try #require(figures.first { $0.key.path == .twoView })
        #expect(twoView.attempts == 1 && twoView.completionRate == 1)
    }

    /// A refusal is not completed, though a method was worked out in it and though a remote model
    /// then supplied the estimate, which an `AttemptOutcome` does not even hold.
    @Test func aRefusalCountsAsNotCompleted() throws {
        let figures = benchmark(meals: [try meal(41, truth: 40)], attempts: [attempt(.oneView, .refusal), attempt()])
        #expect(figures.map(\.completionRate) == [0.5])
        #expect(figures.map(\.attempts) == [2])
    }

    @Test func withNoAttemptInTheLogThereIsNoCompletionRate() throws {
        let figures = benchmark(meals: [try meal(41, truth: 40)], attempts: [])
        #expect(figures.map(\.completionRate) == [nil])
        #expect(figures.map(\.attempts) == [0])
    }

    // MARK: by tier (14.10)

    @Test func theTiersAreOfTheChosenMethodsMealsAlone() throws {
        let fused = BenchmarkKey(path: .oneView, method: "fused")
        let figures = tierBenchmark(meals: [
            try meal(44, truth: 40, tier: .low), try meal(60, truth: 40, tier: .low), try meal(48, truth: 40, fused, tier: .low),
            try meal(90, truth: 40, fused, chosen: false, tier: .low), try meal(41, truth: 40, tier: .high), try meal(41, truth: 40),
            try meal(43, truth: 40, BenchmarkKey(path: .twoView, method: "depth"), tier: .low),
        ])

        #expect(figures.map(\.path) == [.oneView, .oneView, .twoView])
        #expect(figures.map(\.tier) == [.high, .low, .low])
        #expect(figures.map(\.count) == [1, 3, 1])
        #expect(figures.map(\.meanAbsoluteError) == [nil, 32.0 / 3, nil])
        #expect(figures.map(\.withinTenGrams) == [nil, 2.0 / 3, nil])
    }

    // MARK: the scored meals of one meal (1.2, 1.5, 7.6, 14.1)

    private func estimate(models: [RecordedModel] = [RecordedModel(.segmenter, .bundled, "seg-1")], chosen: MethodName = .depth) -> Estimate {
        var estimate = TestAttempt.estimate(chosen: chosen)
        estimate.models = models
        return estimate
    }

    @Test func aMealGivesOneRowForEachMethodWorkedOutWithTheChosenOneMarked() throws {
        let id = TestFoods.attempt(on: .score)
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        let estimate = estimate()
        let rows = ScoredMeal.rows(attempt: id, time: time, estimate: estimate, weighed: TestFoods.weighed(id, carbohydrate: 40))

        #expect(rows.map(\.key.method) == ["depth", "fused", "own"])
        #expect(rows.map(\.key.path) == [.twoView, .twoView, .twoView])
        #expect(rows.map(\.isChosen) == [true, false, false])
        #expect(rows.map(\.estimate) == ["depth", "fused", "own"].map { estimate.total(by: MethodName($0)) })
        #expect(rows.allSatisfy { $0.truth == 40 && $0.attempt == id && $0.time == time })
        #expect(near(rows[0].difference, rows[0].estimate - 40))
    }

    @Test func aChosenBlendHasARowOfItsOwn() throws {
        let id = TestFoods.attempt(on: .score)
        let rows = ScoredMeal.rows(
            attempt: id, time: .now, estimate: estimate(chosen: "depth+fused"), weighed: TestFoods.weighed(id, carbohydrate: 40)
        )
        #expect(rows.map(\.key.method) == ["depth", "fused", "own", "depth+fused"])
        #expect(rows.map(\.isChosen) == [false, false, false, true])
    }

    @Test func aMealWithoutTruthGivesNoRow() {
        let id = TestFoods.attempt(on: .score)
        var partial = TestFoods.weighed(id, carbohydrate: 40)
        partial.foods.append(WeighedRecord.Food(food: "peas", grams: nil, carbohydrate: nil))
        // Weighed, and of a food the database has no carbohydrate for: the total is not known.
        var unknown = TestFoods.weighed(id, carbohydrate: 40)
        unknown.foods.append(WeighedRecord.Food(food: "Trifle", grams: 80, carbohydrate: nil))
        var empty = TestFoods.weighed(id, carbohydrate: 40)
        empty.foods = []

        for weighed in [nil, partial, unknown, empty] {
            #expect(ScoredMeal.rows(attempt: id, time: .now, estimate: estimate(), weighed: weighed).isEmpty)
        }
    }

    @Test func aMealOnTheFitSideOrWithAModelThatIsNotBundledGivesNoRow() {
        let (score, fit) = (TestFoods.attempt(on: .score), TestFoods.attempt(on: .fit))
        #expect(ScoredMeal.rows(attempt: fit, time: .now, estimate: estimate(), weighed: TestFoods.weighed(fit, carbohydrate: 40)).isEmpty)
        for source in [ModelSource.stub, .host] {
            let models = [RecordedModel(.segmenter, .bundled, "seg-1"), RecordedModel(.reconstruction, source, "rec-1")]
            let rows = ScoredMeal.rows(
                attempt: score, time: .now, estimate: estimate(models: models), weighed: TestFoods.weighed(score, carbohydrate: 40)
            )
            #expect(rows.isEmpty, "\(source)")
        }
    }

    /// A meal a remote model made of a refusal has no on-device total (14.1).
    @Test func aMealMadeByARemoteModelAloneGivesNoRow() {
        let id = TestFoods.attempt(on: .score)
        var estimate = estimate()
        estimate.chosenMethod = nil
        estimate.degraded = .measurements
        for row in estimate.foods.indices { estimate.foods[row].methods = [] }
        #expect(ScoredMeal.rows(attempt: id, time: .now, estimate: estimate, weighed: TestFoods.weighed(id, carbohydrate: 40)).isEmpty)
    }

    /// The chosen method gave no food a volume, so the phone showed no total, though another method has one (14.1).
    @Test func aMealWithNoOnDeviceTotalGivesNoRow() {
        let id = TestFoods.attempt(on: .score)
        var estimate = estimate()
        for row in estimate.foods.indices { estimate.foods[row].methods[0].volume = nil }
        #expect(estimate.total(by: .depth) == nil && estimate.total(by: .fused) != nil)
        #expect(ScoredMeal.rows(attempt: id, time: .now, estimate: estimate, weighed: TestFoods.weighed(id, carbohydrate: 40)).isEmpty)
    }

    /// A remote answer applied to a meal replaces its recorded tier (estimation 6.4); the figures are
    /// without any remote answer, so the tier is the one the phone's own estimate had.
    @Test func theTierIsTheOnDeviceEstimatesOwn() throws {
        let id = TestFoods.attempt(on: .score)
        var estimate = estimate()
        estimate.confidence = 0.3
        estimate.tier = nil
        func tier() throws -> Tier? {
            let rows = ScoredMeal.rows(attempt: id, time: .now, estimate: estimate, weighed: TestFoods.weighed(id, carbohydrate: 40))
            return try #require(rows.first { $0.isChosen }).tier
        }
        #expect(try tier() == .low)
        // With a measured bound for the chosen method the tier is the bound's: 0.25 × 48 g is 12 g.
        estimate.order.bounds = ["depth": 0.25]
        #expect(try near(estimate.total(by: .depth), 48) && tier() == .moderate)
    }
}

/// Verdicts, skip tallies and the calibration split (training 1.3, 1.4, 7.6).
struct MeasurementRuleTests {
    @Test(arguments: [
        (9.0, 9.1, 2, Verdict.notWorse), (9.1, 9.1, 2, .notWorse), (9.2, 9.1, 2, .worse), (9.2, 9.1, 1, .notMeasured), (1, 2, 0, .notMeasured),
        (nil, 9.1, 5, .notMeasured), (9.2, nil, 5, .notMeasured),
    ] as [(Double?, Double?, Int, Verdict)])
    func aVerdictNeedsTwoSamplesAndBothFigures(candidate: Double?, incumbent: Double?, n: Int, expected: Verdict) {
        #expect(Verdict.of(candidate: candidate, incumbent: incumbent, n: n) == expected)
    }

    @Test func theVerdictsReadAsTheReportsStateThem() {
        #expect([Verdict.worse, .notWorse, .notMeasured].map(\.rawValue) == ["worse", "not worse", "not measured"])
    }

    private enum Reason: String, CaseIterable {
        case missingBundle = "missing bundle", partial, usedForTraining = "used for training"
    }

    @Test func aSkipTallyPrintsEveryReasonZeroIncluded() {
        var tally = SkipTally<Reason>()
        #expect(tally.description == "missing bundle: 0\npartial: 0\nused for training: 0")
        tally.add(.partial)
        tally.add(.partial)
        tally.add(.usedForTraining)
        #expect(tally.description == "missing bundle: 0\npartial: 2\nused for training: 1")
        #expect(tally.counts.map(\.count) == [0, 2, 1])
        #expect(tally[.partial] == 2 && tally[.missingBundle] == 0)
    }

    /// The hash is over the identity's text as it is stored, in upper case. Beside each is the
    /// first byte of its hash, by `printf calibration-split-1:<identity> | shasum -a 256`.
    @Test(arguments: [
        ("00000000-0000-0000-0000-000000000000", CalibrationSplit.score), // e3
        ("00000000-0000-0000-0000-000000000001", .fit), // b4
        ("00000000-0000-0000-0000-000000000002", .fit), // 2a
        ("A1B2C3D4-0000-4000-8000-000000000000", .fit), // aa; in lower case it would be cf
    ])
    func theSideIsTheParityOfTheFirstByteOfTheHash(id: String, expected: CalibrationSplit) throws {
        let attempt = try #require(UUID(uuidString: id))
        #expect(CalibrationSplit.side(attempt: attempt) == expected)
        #expect(CalibrationSplit.side(attempt: attempt) == CalibrationSplit.side(attempt: attempt))
    }

    @Test func aPartialRecordIsOnTheFitSideWhateverItsIdentity() {
        for side in [CalibrationSplit.fit, .score] {
            let id = TestFoods.attempt(on: side)
            #expect(CalibrationSplit.side(attempt: id, isComplete: false) == .fit)
            #expect(CalibrationSplit.side(attempt: id, isComplete: true) == side)
        }
    }

    @Test func bothSidesGetAboutHalf() {
        let sides = (0..<2000).map { _ in CalibrationSplit.side(attempt: UUID()) }
        #expect((850...1150).contains(sides.count { $0 == .fit }))
    }
}
