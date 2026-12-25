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
