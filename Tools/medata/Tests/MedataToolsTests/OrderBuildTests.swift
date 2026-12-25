import ArgumentParser
import Foundation
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// `medata order build`: one estimate order for each capture path, from the errors of every entry
/// on the same weighed captures (training 16.10, 16.11, 8.10).
struct OrderBuildTests {
    private typealias Evidence = OrderFit.Evidence

    /// The same captures in every test, each weighed at 100 g of carbohydrate.
    private static func captures(_ count: Int) -> [UUID] {
        (0..<count).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0))! }
    }

    /// Each method's estimate is so many grams over the weighed 100 g, by the capture's place.
    private static func evidence(_ count: Int, _ over: [MethodName: @Sendable (Int) -> Double]) -> Evidence {
        let captures = captures(count)
        var evidence = Evidence()
        for (place, capture) in captures.enumerated() {
            evidence.truth[capture] = 100
            for (method, over) in over { evidence.estimates[method.rawValue, default: [:]][capture] = 100 + over(place) }
        }
        return evidence
    }

    private static func names(_ result: OrderFit.Result) -> [String] { result.order.entries.map(\.boundKey) }

    private static let defaultNames = ["depth", "fused", "scaled", "card", "stereo", "own"]

    // MARK: the test

    /// The generator's first values from seed 0, as its authors give them.
    @Test func theSignFlipsComeFromSplitMix64StartedFromZero() {
        var generator = SplitMix64(seed: 0)
        #expect([generator.next(), generator.next(), generator.next()] == [0xE220_A839_7B1D_CDAF, 0x6E78_9E6A_A1B9_65F4, 0x06C4_5D18_8009_454F])
    }

    /// With one difference of −1 the observed mean is −1, and a flip gives it again only where the
    /// bit is not set. The bits are taken from the lowest of each value: 0x…CDAF ends 1111.
    @Test func eachDifferenceIsNegatedByTheNextBitAndPCountsTheObserved() {
        #expect(SignFlip.p([-1], flips: 4) == 1.0 / 5)
        #expect(SignFlip.p([-1], flips: 8) == (1.0 + 2) / 9)
        let unset = 64 - (0xE220_A839_7B1D_CDAF as UInt64).nonzeroBitCount
        #expect(SignFlip.p([-1], flips: 64) == Double(1 + unset) / 65)
        // Two differences use two bits a flip: of 11, 11, 10 and 10 none gives −2 again.
        #expect(SignFlip.p([-1, -1], flips: 4) == 1.0 / 5)
    }

    /// p is the share of means at or below the observed one.
    @Test func aLowerEntryThatIsAlwaysWorseHasAPOfOneAndOneAlwaysBetterTheSmallest() {
        #expect(SignFlip.p([Double](repeating: 3, count: 30)) == 1)
        #expect(SignFlip.p([Double](repeating: -3, count: 30)) == 1.0 / 10001)
        #expect(SignFlip.p([Double](repeating: 0, count: 30)) == 1)
    }

    // MARK: promotion

    /// 16.10: with 29 captures nothing is resolved, whatever the difference.
    @Test func withFewerThanThirtySharedCapturesEveryPairIsUnresolvedAndTheStartIsReturned() {
        let few = OrderFit.path(start: nil, evidence: Self.evidence(29, [.depth: { _ in 10 }, .fused: { _ in 1 }]))
        #expect(Self.names(few) == Self.defaultNames)
        #expect(few.pairs.allSatisfy { !$0.moved && $0.p == nil })
        #expect(few.pairs.first?.shared == 29 && few.pairs.first?.meanDifference == -9)
        #expect(few.pairs.map(\.lower) == ["fused", "scaled", "card", "stereo", "own"])

        let enough = OrderFit.path(start: nil, evidence: Self.evidence(30, [.depth: { _ in 10 }, .fused: { _ in 1 }]))
        #expect(Self.names(enough) == ["fused", "depth", "scaled", "card", "stereo", "own"])
        #expect(enough.pairs.first?.moved == true && enough.pairs.first?.p == 1.0 / 10001 && enough.pairs.first?.shared == 30)
    }

    /// Q45: `scaled` passes `fused` and then `depth`; `fused`, 3 g better and 3 g worse by turns, passes nothing.
    @Test func aClearlyBetterEntryClimbsOnePlaceAtATimeAndANoisyOneDoesNotMove() {
        let evidence = Self.evidence(40, [.depth: { _ in 10 }, .fused: { $0.isMultiple(of: 2) ? 13 : 7 }, .scaled: { _ in 5 }, .own: { _ in 1 }])
        let result = OrderFit.path(start: nil, evidence: evidence)
        #expect(Self.names(result) == ["scaled", "depth", "fused", "card", "stereo", "own"])
        #expect(result.pairs.map { "\($0.lower)>\($0.higher) \($0.moved ? "moved" : "unresolved")" } == [
            "fused>depth unresolved", "scaled>fused moved", "scaled>depth moved", "card>fused unresolved", "stereo>card unresolved",
            // The best of all, and still below an entry no capture has scored.
            "own>stereo unresolved",
        ])
        let noisy = result.pairs.first
        #expect(noisy?.meanDifference == 0 && (noisy?.p ?? 0) > 0.05)
    }

    /// It is tried against each new neighbour until its first failure.
    @Test func anEntryStopsBelowTheFirstEntryItDoesNotBeat() {
        let start = PathOrder(entries: [.method(.depth), .method(.fused), .method(.scaled)])
        let result = OrderFit.path(start: start, evidence: Self.evidence(30, [.depth: { _ in 5 }, .fused: { _ in 10 }, .scaled: { _ in 7 }]))
        #expect(Self.names(result) == ["depth", "scaled", "fused", "card", "stereo", "own"])
        #expect(result.pairs.prefix(3).map(\.moved) == [false, true, false])
        #expect(result.pairs[2].lower == "scaled" && result.pairs[2].higher == "depth" && result.pairs[2].p == 1)
    }

    /// Only the captures both entries were scored on count.
    @Test func thePairIsTestedOnTheCapturesBothWereScoredOn() {
        var evidence = Self.evidence(40, [.depth: { _ in 10 }])
        for capture in Self.captures(40).suffix(29) { evidence.estimates["fused", default: [:]][capture] = 101 }
        let result = OrderFit.path(start: nil, evidence: evidence)
        #expect(result.pairs.first?.shared == 29 && result.pairs.first?.moved == false)
        #expect(result.figures.first { $0.entry == "fused" }?.count == 29 && result.figures.first { $0.entry == "depth" }?.count == 40)
    }

    // MARK: the start

    /// 16.10: the previous order, then what it lacks: methods in the method table's order, then remote entries by model.
    @Test func theStartIsThePreviousOrderWithWhatItLacksAppended() {
        var evidence = Evidence()
        evidence.remoteModels = ["b-model", "a-model"]
        let previous = PathOrder(entries: [.method(.own), .remote("gone-model", way: .whole), .method(.depth)])
        let appended = ["fused", "scaled", "card", "stereo", "remote:a-model:whole", "remote:a-model:named", "remote:b-model:whole", "remote:b-model:named"]
        #expect(Self.names(OrderFit.path(start: previous, evidence: evidence)) == ["own", "depth"] + appended)
        #expect(Self.names(OrderFit.path(start: nil, evidence: evidence)) == Self.defaultNames + appended.suffix(4))
        // A method the build carries beyond the table comes after the table's.
        #expect(Self.names(OrderFit.path(start: nil, evidence: Evidence(), carried: EstimateOrder.defaultMethods + ["lidar2"])) == Self.defaultNames + ["lidar2"])
    }

    // MARK: the report

    /// 16.11: each entry's place, n and error with its interval, as the benchmark works them out.
    @Test func eachEntryHasItsPlaceItsCountAndItsErrorWithTheInterval() throws {
        let result = OrderFit.path(start: nil, evidence: Self.evidence(30, [.depth: { $0 < 15 ? 4 : 8 }, .fused: { _ in 1 }]))
        #expect(result.figures.map(\.entry) == ["fused", "depth", "scaled", "card", "stereo", "own"])
        let depth = result.figures[1]
        #expect(depth.count == 30 && depth.meanAbsoluteError == 6)
        // The standard deviation of fifteen 4s and fifteen 8s, over 29.
        #expect(abs(try #require(depth.interval) - 1.96 * (120.0 / 29).squareRoot() / 30.0.squareRoot()) < 1e-12)
        #expect(result.figures[2].count == 0 && result.figures[2].meanAbsoluteError == nil && result.figures[2].interval == nil)
    }
}

/// The command over a corpus: which captures and answers it reads, and the file it writes.
struct OrderBuildCorpusTests {
    private let folder: TemporaryFolder
    private let test: TestCorpus

    init() throws {
        folder = try TemporaryFolder()
        test = try TestCorpus()
    }

    @discardableResult
    private func add(on side: CalibrationSplit = .score, path: CapturePath = .oneView, use: CaptureUse? = nil) async throws -> UUID {
        let record = try await TestCapture.richRecord(TestFoods.attempt(on: side), path: path)
        let total = try #require(try record.estimate.totals.carbohydrate)
        try test.add(record, weighed: TestFoods.weighed(record.input.attempt, carbohydrate: total + 5), use: use)
        return record.input.attempt
    }

    private func count(_ report: Report, _ path: CapturePath, _ entry: String) throws -> Int? {
        try report.rows("entries").first { $0["path"] as? String == path.rawValue && $0["entry"] as? String == entry }?["captures"] as? Int
    }

    /// 16.10, 7.6, 8.10: two scored captures in 1-view, one of them with an answer marked for rescoring, and one in 2-view.
    @Test func onlyScoringSideCapturesOfThePathAndAnswersNotMarkedRescoreAreUsed() async throws {
        let scored = try await add()
        let stale = try await add()
        try await add(on: .fit)
        try await add(use: .training)
        try await add(path: .twoView)
        _ = try await RemoteScore(model: TestRemote.model, client: TestRemote(), order: .default).report([], in: test.corpus)
        try test.execute("UPDATE remote_scores SET rescore = 1 WHERE attempt = '\(stale.uuidString)'")

        let (order, report) = try await OrderBuild(previous: nil).build(in: test.corpus)
        let (whole, named) = ("remote:claude-sonnet-5-6:whole", "remote:claude-sonnet-5-6:named")
        #expect(try count(report, .oneView, "depth") == 2 && count(report, .twoView, "depth") == 1)
        #expect(try count(report, .oneView, "own") == 2)
        #expect(try count(report, .oneView, whole) == 1 && count(report, .oneView, named) == 1)
        #expect(try count(report, .twoView, whole) == 1 && count(report, .twoView, named) == 1)
        // Each model that has been scored gives two entries, at the end of each path's order.
        for path in CapturePath.allCases {
            #expect(order.paths[path]?.entries.suffix(2) == [.remote("claude-sonnet-5-6", way: .whole), .remote("claude-sonnet-5-6", way: .named)])
        }
        #expect(report.skips == ["used for training": 1])
        #expect(report.text.hasSuffix(Report.weighedByChoice))
        // The phone's estimate was 5 g under on both, by `depth`.
        let depth = try #require(try report.rows("entries").first { $0["path"] as? String == "oneView" && $0["entry"] as? String == "depth" })
        #expect(depth["place"] as? Int == 1 && abs((depth["mean_absolute_error"] as? Double ?? 0) - 5) < 1e-9 && (depth["interval"] as? Double ?? 1) < 1e-9)
        _ = scored
    }

    /// An answer to a request that carried another method's volumes than the order now chooses is left out, marked or not.
    @Test func anAnswerForAnotherMethodThanThePreviousOrderChoosesIsLeftOut() async throws {
        try await add()
        _ = try await RemoteScore(model: TestRemote.model, client: TestRemote(), order: .default).report([], in: test.corpus)
        let report = try await OrderBuild(previous: .ownFirst).build(in: test.corpus).report
        #expect(try count(report, .oneView, "remote:claude-sonnet-5-6:whole") == 0)
        #expect(try count(report, .oneView, "own") == 1)
    }

    /// 16.11: every pair tested is listed with its captures, its mean difference, p and what came of it.
    @Test func theReportListsEachPairTested() async throws {
        try await add()
        let report = try await OrderBuild(previous: nil).build(in: test.corpus).report
        let pairs = try report.rows("pairs").filter { $0["path"] as? String == "oneView" }
        #expect(pairs.count == 5 && pairs.allSatisfy { $0["result"] as? String == "unresolved" && $0["p"] is NSNull })
        let first = try #require(pairs.first)
        #expect(first["lower"] as? String == "fused" && first["higher"] as? String == "depth" && first["shared"] as? Int == 1)
        #expect(first["mean_difference"] is Double)
    }

    /// 16.10: nothing in the file is of the run, so the same corpus gives the same bytes.
    @Test func theSameCorpusGivesByteEqualFilesThatDecodeAsAnEstimateOrder() async throws {
        for _ in 0..<3 { try await add() }
        try await add(path: .twoView)
        let previous = folder.url.appending(path: "previous.json")
        try JSONEncoder().encode(EstimateOrder.ownFirst).write(to: previous)
        var files: [Data] = []
        for name in ["first.json", "second.json"] {
            let out = folder.url.appending(path: name)
            let command = try #require(try Medata.parseAsRoot([
                "order", "build", "--previous", previous.path(percentEncoded: false), "--out", out.path(percentEncoded: false),
                "--corpus", test.corpus.folder.path(percentEncoded: false),
            ]) as? OrderBuildCommand)
            try await command.run()
            files.append(try Data(contentsOf: out))
        }
        #expect(files[0] == files[1])
        let order = try JSONDecoder().decode(EstimateOrder.self, from: files[0])
        #expect(order.version.wholeMatch(of: /[0-9a-f]{12}/) != nil)
        #expect(Set(order.paths.keys) == Set(CapturePath.allCases))
        // The previous order's start, with nothing resolved on three captures.
        #expect(order.paths[.oneView]?.entries.map(\.boundKey) == ["own", "depth", "fused", "scaled", "card", "stereo"])
        #expect(order.paths.values.allSatisfy { !$0.setByUser })
    }

    @Test func withNoPreviousOrderTheStartIsTheDefault() async throws {
        let order = try await OrderBuild(previous: nil).build(in: test.corpus).order
        for path in CapturePath.allCases { #expect(order.paths[path]?.entries == PathOrder.default.entries) }
    }
}

/// Blends and measured bounds (training 16.14, 16.15), and the file that carries them.
struct OrderBlendTests {
    private typealias Evidence = OrderFit.Evidence

    private static func captures(_ count: Int) -> [UUID] {
        (0..<count).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0))! }
    }

    /// `depth` and `fused` each so many grams over the weighed 100 g, and their blend at every weight.
    private static func evidence(_ count: Int, depth: (Int) -> Double, fused: (Int) -> Double) -> Evidence {
        var evidence = Evidence()
        var blend = OrderFit.Blend(first: .depth, second: .fused)
        for (place, capture) in captures(count).enumerated() {
            let (first, second) = (100 + depth(place), 100 + fused(place))
            evidence.truth[capture] = 100
            evidence.estimates["depth", default: [:]][capture] = first
            evidence.estimates["fused", default: [:]][capture] = second
            blend.totals[capture] = (0...20).map { step in
                let weight = Double(step) / 20
                return weight * first + (1 - weight) * second
            }
        }
        evidence.blends = [blend]
        return evidence
    }

    private static let two: [MethodName] = [.depth, .fused]

    /// 16.14: 10 g over and 30 g under meet the weighed total at three parts to one.
    @Test func aPairWithThirtySharedCapturesGetsTheWeightOfLowestError() throws {
        let result = OrderFit.path(start: nil, evidence: Self.evidence(30, depth: { _ in 10 }, fused: { _ in -30 }), carried: Self.two)
        let blend = try #require(result.order.entries.first { $0.boundKey == "depth+fused" })
        #expect(blend == .blend("depth+fused", weights: [.depth: 0.75, .fused: 0.25]))
        #expect(result.blends.map(\.name) == ["depth+fused"] && result.blends.first?.shared == 30)
        let figures = try #require(result.figures.first { $0.entry == "depth+fused" })
        #expect(figures.count == 30)
        #expect(abs(try #require(figures.meanAbsoluteError)) < 1e-9)
    }

    @Test func aPairWithTwentyNineGetsNone() {
        let result = OrderFit.path(start: nil, evidence: Self.evidence(29, depth: { _ in 10 }, fused: { _ in -30 }), carried: Self.two)
        #expect(result.order.entries == [.method(.depth), .method(.fused)] && result.blends.isEmpty)
    }

    /// Every weight is a step of 0.05 from 0 to 1, and the two sum to 1.
    @Test(arguments: [(3.0, -17.0, 0.85), (1, -1, 0.5), (-4, 0, 0), (0, 9, 1), (19, -1, 0.05)])
    func theWeightsAreStepsOfFiveHundredthsThatSumToOne(depth: Double, fused: Double, weight: Double) throws {
        let result = OrderFit.path(start: nil, evidence: Self.evidence(30, depth: { _ in depth }, fused: { _ in fused }), carried: Self.two)
        guard case .blend(_, let weights)? = result.order.entries.first(where: { $0.boundKey == "depth+fused" }) else {
            Issue.record("no blend")
            return
        }
        let (first, second) = (try #require(weights[.depth]), try #require(weights[.fused]))
        #expect(first == weight)
        #expect(first + second == 1 && weights.count == 2)
    }

    /// 16.14. Sixteen captures on which `depth` is right and `fused` 20 g under, fifteen on which
    /// `fused` is right and `depth` 21 g over: all of them say `depth` alone, with a mean error of
    /// 315 / 31. Without one of the sixteen the rest say `fused` alone, which is 20 g out on it;
    /// without one of the fifteen they say `depth` alone, which is 21 g out on it.
    @Test func aBlendsErrorOnEachCaptureUsesTheWeightFittedWithoutIt() throws {
        let evidence = Self.evidence(31, depth: { $0 < 16 ? 0 : 21 }, fused: { $0 < 16 ? -20 : 0 })
        let result = OrderFit.path(start: nil, evidence: evidence, carried: Self.two)
        #expect(result.order.entries.contains(.blend("depth+fused", weights: [.depth: 1, .fused: 0])))
        let figures = try #require(result.figures.first { $0.entry == "depth+fused" })
        let leftOut: Double = 635.0 / 31
        #expect(abs(try #require(figures.meanAbsoluteError) - leftOut) < 1e-9)
        let depth = try #require(result.figures.first { $0.entry == "depth" }?.meanAbsoluteError)
        let alone: Double = 315.0 / 31
        #expect(abs(depth - alone) < 1e-9)
    }

    /// A new blend joins after the methods and before the remote entries, and climbs like any entry.
    @Test func blendsComeAfterTheMethodsAndBeforeTheRemoteEntriesAndAreTestedForPromotion() {
        var evidence = Self.evidence(29, depth: { _ in 10 }, fused: { _ in -30 })
        evidence.remoteModels = ["a-model"]
        #expect(OrderFit.path(start: nil, evidence: evidence).order.entries.map(\.boundKey) == [
            "depth", "fused", "scaled", "card", "stereo", "own", "remote:a-model:whole", "remote:a-model:named",
        ])
        evidence = Self.evidence(30, depth: { _ in 10 }, fused: { _ in -30 })
        evidence.remoteModels = ["a-model"]
        let held = OrderFit.path(start: nil, evidence: evidence)
        // Below `own`, which no capture has scored.
        #expect(held.order.entries.map(\.boundKey) == [
            "depth", "fused", "scaled", "card", "stereo", "own", "depth+fused", "remote:a-model:whole", "remote:a-model:named",
        ])
        let climbed = OrderFit.path(start: nil, evidence: evidence, carried: Self.two)
        #expect(climbed.order.entries.map(\.boundKey) == ["depth+fused", "depth", "fused", "remote:a-model:whole", "remote:a-model:named"])
        #expect(climbed.pairs.prefix(3).map { "\($0.lower)>\($0.higher) \($0.moved)" } == ["fused>depth false", "depth+fused>fused true", "depth+fused>depth true"])
    }

    /// The previous order's blend keeps its place and takes the weights fitted now; one that can no longer be fitted goes.
    @Test func aBlendOfThePreviousOrderKeepsItsPlaceWithNewWeights() {
        let previous = PathOrder(entries: [.blend("depth+fused", weights: [.depth: 0.5, .fused: 0.5]), .method(.fused), .method(.depth)])
        // Appended, it would stay below `own`, which no capture has scored.
        let fitted = OrderFit.path(start: previous, evidence: Self.evidence(30, depth: { _ in 10 }, fused: { _ in -30 }))
        #expect(fitted.order.entries.first == .blend("depth+fused", weights: [.depth: 0.75, .fused: 0.25]))
        #expect(fitted.order.entries.count == 7)
        let few = OrderFit.path(start: previous, evidence: Self.evidence(29, depth: { _ in 10 }, fused: { _ in -30 }))
        #expect(few.order.entries.map(\.boundKey) == ["fused", "depth", "scaled", "card", "stereo", "own"])
    }

    // MARK: bounds

    /// Estimates of 100 g that are 1 g to n g out, so the ratios are 0.01 to n / 100.
    private static func out(_ count: Int, zeros: Int = 0) -> Evidence {
        var evidence = Evidence()
        for (place, capture) in captures(count + zeros).enumerated() {
            evidence.truth[capture] = place < count ? 100 + Double(place + 1) : 7
            evidence.estimates["depth", default: [:]][capture] = place < count ? 100 : 0
        }
        return evidence
    }

    /// 16.15: the ⌈0.9 × (n + 1)⌉-th smallest ratio, over the captures with an estimate above 0 g.
    @Test(arguments: [(9, 9), (10, 10), (19, 18), (29, 27), (30, 28), (99, 90)])
    func theBoundIsTheRatioAtTheNinetiethPercentPlace(count: Int, place: Int) throws {
        let result = OrderFit.path(start: nil, evidence: Self.out(count))
        let depth = try #require(result.figures.first { $0.entry == "depth" })
        #expect(depth.boundCount == count)
        #expect(abs(try #require(depth.bound) - Double(place) / 100) < 1e-12)
        #expect(result.order.bounds.keys.sorted() == ["depth"] && result.order.bounds["depth"] == depth.bound)
    }

    @Test func eightCapturesGiveNoBoundAndAnEstimateOfNothingIsNotCounted() throws {
        let eight = OrderFit.path(start: nil, evidence: Self.out(8, zeros: 3))
        let figures = try #require(eight.figures.first { $0.entry == "depth" })
        #expect(figures.bound == nil && figures.boundCount == 8 && figures.count == 11 && eight.order.bounds.isEmpty)
        let nine = OrderFit.path(start: nil, evidence: Self.out(9, zeros: 3))
        #expect(nine.order.bounds == ["depth": 0.09] && nine.figures.first { $0.entry == "depth" }?.boundCount == 9)
    }

    // MARK: the file

    /// 16.11, 16.14, 16.15: thirty weighed captures give blends and bounds, the file carries them,
    /// the app's own type reads them, and the estimator can choose a blend by them.
    @Test func theOrderFileCarriesEachBlendsWeightsAndEachEntrysBound() async throws {
        let test = try TestCorpus()
        var (attempt, total) = (UUID(), 0.0)
        for _ in 0..<30 {
            let record = try await TestCapture.richRecord(TestFoods.attempt(on: .score))
            (attempt, total) = (record.input.attempt, try #require(try record.estimate.totals.carbohydrate))
            try test.add(record, weighed: TestFoods.weighed(attempt, carbohydrate: total + 5))
        }
        let (order, report) = try await OrderBuild(previous: nil).build(in: test.corpus)
        let file = try OrderBuild.file(order)
        let decoded = try JSONDecoder().decode(EstimateOrder.self, from: file)
        #expect(decoded == order)

        let path = try #require(decoded.paths[.oneView])
        let blends = path.entries.compactMap { entry -> [MethodName: Double]? in
            if case .blend(_, let weights) = entry { weights } else { nil }
        }
        #expect(path.entries.contains { $0.boundKey == "depth+own" } && blends.count >= 3)
        for weights in blends {
            #expect(weights.count == 2 && abs(weights.values.reduce(0, +) - 1) < 1e-12)
            for weight in weights.values { #expect((0...1).contains(weight) && abs(weight * 20 - (weight * 20).rounded()) < 1e-12) }
        }
        // Every capture is the same: `depth` gave `total`, 5 g under.
        #expect(abs(try #require(path.bound(for: .method(.depth))) - 5 / total) < 1e-9)
        #expect(["depth", "own", "depth+own"].allSatisfy { path.bounds[$0] != nil } && path.bounds["card"] == nil)
        #expect(decoded.paths[.twoView]?.bounds.isEmpty == true)
        let text = String(decoding: file, as: UTF8.self)
        #expect(text.contains("\"weights\"") && text.contains("\"bounds\"") && !text.contains("setByUser"))

        // 16.11: each bound with its n, and each blend with its weights.
        let depth = try #require(try report.rows("entries").first { $0["path"] as? String == "oneView" && $0["entry"] as? String == "depth" })
        #expect(depth["bound"] as? Double == path.bounds["depth"] && depth["bound_captures"] as? Int == 30)
        #expect(try report.rows("blends").contains { $0["path"] as? String == "oneView" && $0["blend"] as? String == "depth+own" && $0["shared"] as? Int == 30 })

        // 16.11: the build prints the order from the file as it is written.
        let root = try TemporaryFolder()
        for folder in ["Config", "Medata/Resources"] {
            try FileManager.default.createDirectory(at: root.url.appending(path: folder), withIntermediateDirectories: true)
        }
        try file.write(to: root.url.appending(path: "Medata/Resources/estimate-order.json"))
        try Data(#"{"order":{"version":"\#(order.version)","sha256":"\#(file.sha256)"}}"#.utf8).write(to: root.url.appending(path: "Config/bundled.json"))
        let script = Process()
        script.executableURL = Datasets.tools.appending(path: "../Config/print-bundled.sh").standardized
        script.environment = ProcessInfo.processInfo.environment.merging(["SRCROOT": root.url.path(percentEncoded: false)]) { $1 }
        let output = Pipe()
        (script.standardOutput, script.standardError) = (output, output)
        let wait = try script.start()
        let printed = String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self).split(separator: "\n").map(String.init)
        wait()
        #expect(script.terminationStatus == 0 && printed.count == 3 && printed.first == "bundled order \(order.version)")
        #expect(printed.contains { $0.hasPrefix("bundled order oneView: ") && $0.contains("depth+own [depth ") && $0.contains(" bound ") })
        #expect(printed.last == "bundled order twoView: depth, fused, scaled, card, stereo, own")

        // The estimator chooses the blend where the order puts it first, and gives it the bound's tier.
        var first = order
        let blend = try #require(path.entries.first { $0.boundKey == "depth+own" })
        first.paths[.oneView]?.entries = [blend] + path.entries.filter { $0 != blend }
        let replayed = try await Replay(order: first).run(try #require(try test.corpus.openBundle(attempt)))
        #expect(try replayed.estimate.chosenMethod == "depth+own" && replayed.estimate.tierBound == path.bounds["depth+own"])
    }
}
