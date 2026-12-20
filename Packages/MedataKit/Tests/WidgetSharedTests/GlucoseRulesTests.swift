import Foundation
import Testing
@testable import WidgetShared

/// The pure rules of glucose design, Shared types and rules: unit conversion and minute (1.3, 2.1),
/// current glucose (8.1), trend (8.5, 8.6) and status (9.3).
struct GlucoseRulesTests {
    /// A whole minute, so offsets in whole seconds are exact.
    static let base = Date(timeIntervalSince1970: 1_800_000_000)

    static func at(_ minutes: Double, seconds: Double = 0) -> Date {
        base.addingTimeInterval(minutes * 60 + seconds)
    }

    static func cgm(_ minutes: Double, _ mmol: Double) -> GlucosePoint {
        GlucosePoint(time: at(minutes), mmol: mmol, provenance: .cgm, seq: nil)
    }

    static func bgl(_ minutes: Double, _ mmol: Double) -> GlucosePoint {
        GlucosePoint(time: at(minutes), mmol: mmol, provenance: .bgl, seq: nil)
    }

    // MARK: Unit conversion (1.3)

    /// Integer values from LibreLinkUp closest to a half-tenth, on both sides, and values that
    /// land exactly on a half-tenth, which round away from zero rather than to even.
    @Test(arguments: [
        (100.0, 5.5),      // 55.4994 tenths
        (91.0, 5.1),       // 50.5045
        (109.0, 6.0),      // 60.4944
        (300.0, 16.6),     // 166.4983
        (491.0, 27.3),     // 272.5022
        (500.0, 27.7),     // 277.4972
        (18.0, 1.0),       // 9.9899
        (18.91911, 1.1),   // exactly 10.5
        (26.12639, 1.5),   // exactly 14.5
    ])
    func mgPerDlIsDividedAndRoundedOnce(mgPerDl: Double, mmol: Double) {
        #expect(GlucoseRules.mmol(fromMgPerDl: mgPerDl) == mmol)
    }

    // MARK: Minute (2.1)

    @Test func aReadingBelongsToTheNearestMinute() {
        let minute = GlucoseRules.minute(of: Self.base)
        #expect(minute == 30_000_000)
        #expect(GlucoseRules.minute(of: Self.at(0, seconds: 29.999)) == minute)
        #expect(GlucoseRules.minute(of: Self.at(0, seconds: -30)) == minute)
        #expect(GlucoseRules.minute(of: Self.at(0, seconds: -30.001)) == minute - 1)
    }

    @Test func aReadingExactlyBetweenTwoMinutesBelongsToTheLater() {
        let minute = GlucoseRules.minute(of: Self.base)
        #expect(GlucoseRules.minute(of: Self.at(0, seconds: 30)) == minute + 1)
        #expect(GlucoseRules.minute(of: Self.at(0, seconds: 89.999)) == minute + 1)
        #expect(GlucoseRules.minute(of: Self.at(0, seconds: 90)) == minute + 2)
    }

    @Test func aMinuteBefore1970IsFloored() {
        #expect(GlucoseRules.minute(of: Date(timeIntervalSince1970: -30)) == 0)
        #expect(GlucoseRules.minute(of: Date(timeIntervalSince1970: -30.001)) == -1)
        #expect(GlucoseRules.minute(of: Date(timeIntervalSince1970: -90)) == -1)
    }

    // MARK: Current glucose (8.1)

    static let holdSettings = Array(stride(from: 5, through: 30, by: 5))

    @Test(arguments: holdSettings)
    func aBglReadingInsideTheHoldWindowIsCurrent(minutes: Int) {
        let hold = TimeInterval(minutes * 60)
        let held = Self.bgl(0, 6.0)
        let points = [held, Self.cgm(1, 7.0), Self.cgm(Double(minutes), 7.2)]
        // The window includes its start: the reading is exactly `hold` old.
        #expect(GlucoseRules.current(points, holdWindow: hold, at: Self.at(Double(minutes))) == held)
    }

    @Test(arguments: holdSettings)
    func aBglReadingJustOutsideTheHoldWindowGivesWayToTheLatest(minutes: Int) {
        let hold = TimeInterval(minutes * 60)
        let latest = Self.cgm(Double(minutes), 7.2)
        let points = [Self.bgl(0, 6.0), Self.cgm(1, 7.0), latest]
        let instant = Self.at(Double(minutes), seconds: 0.001)
        #expect(GlucoseRules.current(points, holdWindow: hold, at: instant) == latest)
    }

    @Test func aLaterCgmReadingDuringAHoldDoesNotReplaceTheBgl() {
        let held = Self.bgl(0, 5.0)
        let points = [Self.cgm(-1, 9.0), held, Self.cgm(1, 9.1), Self.cgm(2, 9.2)]
        #expect(GlucoseRules.current(points, holdWindow: 15 * 60, at: Self.at(2)) == held)
    }

    @Test func theLatestOfTwoHeldBglReadingsIsCurrent() {
        let latest = Self.bgl(4, 5.5)
        let points = [Self.bgl(0, 5.0), latest, Self.cgm(5, 9.0)]
        #expect(GlucoseRules.current(points, holdWindow: 15 * 60, at: Self.at(6)) == latest)
    }

    @Test func withNoHeldBglTheLatestReadingOfEitherProvenanceIsCurrent() {
        let latestCgm = Self.cgm(40, 8.0)
        #expect(GlucoseRules.current([Self.bgl(0, 5.0), latestCgm], holdWindow: 15 * 60, at: Self.at(41)) == latestCgm)
        let latestBgl = Self.bgl(50, 6.0)
        #expect(GlucoseRules.current([Self.cgm(0, 5.0), latestBgl], holdWindow: 15 * 60, at: Self.at(80)) == latestBgl)
    }

    @Test func aReadingTimedAfterTheInstantDoesNotCount() {
        let earlier = Self.cgm(0, 5.0)
        #expect(GlucoseRules.current([earlier, Self.cgm(2, 9.0)], holdWindow: 15 * 60, at: Self.at(1)) == earlier)
        #expect(GlucoseRules.current([earlier, Self.bgl(2, 9.0)], holdWindow: 15 * 60, at: Self.at(1)) == earlier)
        #expect(GlucoseRules.current([Self.bgl(2, 9.0)], holdWindow: 15 * 60, at: Self.at(1)) == nil)
    }

    @Test func aReadingTimedAtTheInstantCounts() {
        let point = Self.cgm(1, 5.0)
        #expect(GlucoseRules.current([point], holdWindow: 15 * 60, at: Self.at(1)) == point)
    }

    @Test func withNoReadingThereIsNoCurrentGlucose() {
        #expect(GlucoseRules.current([], holdWindow: 15 * 60, at: Self.base) == nil)
    }

    @Test(arguments: 0..<200)
    func theCurrentReadingIsNeverAfterTheInstantAndALaterPointNeverAltersIt(seed: Int) {
        var random = SplitMix64(seed: UInt64(seed))
        let points = Self.randomPoints(using: &random)
        let hold = TimeInterval(Int.random(in: 1...6, using: &random) * 5 * 60)
        let instant = Self.at(Double.random(in: -10...130, using: &random).rounded())
        let current = GlucoseRules.current(points, holdWindow: hold, at: instant)
        if let current {
            #expect(current.time <= instant, "seed \(seed)")
        }
        var later = points
        let insertAt = Int.random(in: 0...later.count, using: &random)
        let offset = Double.random(in: 0.001...3600, using: &random)
        let provenance: Provenance = Bool.random(using: &random) ? .cgm : .bgl
        later.insert(GlucosePoint(time: instant.addingTimeInterval(offset), mmol: 9.9, provenance: provenance, seq: nil), at: insertAt)
        #expect(GlucoseRules.current(later, holdWindow: hold, at: instant) == current, "seed \(seed)")
    }

    // MARK: Trend (8.5, 8.6)

    /// Two `cgm` readings 10 minutes apart rising or falling by `change` give a slope of `change / 10`.
    static func trend(change: Double, provenance: Provenance = .cgm) -> Trend? {
        let points = [
            GlucosePoint(time: at(-10), mmol: 8.0, provenance: provenance, seq: nil),
            GlucosePoint(time: at(0), mmol: 8.0 + change, provenance: provenance, seq: nil),
        ]
        return GlucoseRules.trend(points, at: base)
    }

    /// Each threshold of 8.6 just below and just above, both signs.
    @Test(arguments: [
        (0.0, Trend.steady),
        (0.55, .steady), (0.57, .risingSlowly),
        (1.1, .risingSlowly), (1.12, .rising),
        (1.65, .rising), (1.67, .risingFast),
        (-0.55, .steady), (-0.57, .fallingSlowly),
        (-1.1, .fallingSlowly), (-1.12, .falling),
        (-1.65, .falling), (-1.67, .fallingFast),
    ])
    func eachThresholdSeparatesTwoStates(change: Double, expected: Trend) {
        #expect(Self.trend(change: change) == expected)
    }

    /// A slope equal to a threshold is in the state above it (8.6: "0.056 to below 0.111").
    @Test(arguments: [
        (0.56, Trend.risingSlowly), (1.11, .rising), (1.66, .risingFast),
        (-0.56, .fallingSlowly), (-1.11, .falling), (-1.66, .fallingFast),
    ])
    func aSlopeEqualToAThresholdTakesTheStateAbove(change: Double, expected: Trend) {
        #expect(Self.trend(change: change) == expected)
        // The same slope over the whole 30 minutes, from three readings.
        let points = [Self.cgm(-30, 8.0), Self.cgm(-15, 8.0 + change * 1.5), Self.cgm(0, 8.0 + change * 3)]
        #expect(GlucoseRules.trend(points, at: Self.base) == expected)
    }

    @Test func theSlopeIsTheLeastSquaresFitOfEveryReading() {
        // Least squares gives 0.042 per minute, steady. The first and last readings alone would
        // give 0.1, rising slowly, and the last two 2.0, rising fast.
        let points = [Self.cgm(-20, 5.0), Self.cgm(-2, 5.0), Self.cgm(-1, 5.0), Self.cgm(0, 7.0)]
        #expect(GlucoseRules.trend(points, at: Self.base) == .steady)
    }

    @Test func fewerThanTwoReadingsGiveNoTrend() {
        #expect(GlucoseRules.trend([], at: Self.base) == nil)
        #expect(GlucoseRules.trend([Self.cgm(-10, 5.0)], at: Self.base) == nil)
    }

    @Test func readingsSpanningLessThanTenMinutesGiveNoTrend() {
        let points = [Self.cgm(-9, 5.0), Self.cgm(-5, 6.0), Self.cgm(0, 7.0)]
        #expect(GlucoseRules.trend(points, at: Self.base) == nil)
        let tenMinutes = [Self.cgm(-10, 5.0), Self.cgm(0, 7.0)]
        #expect(GlucoseRules.trend(tenMinutes, at: Self.base) == .risingFast)
    }

    @Test func onlyTheThirtyMinutesBeforeTheInstantCount() {
        // At exactly 30 minutes the reading counts; a millisecond earlier it does not.
        let atEdge = [Self.cgm(-30, 5.0), Self.cgm(-20, 5.0), Self.cgm(0, 5.0)]
        #expect(GlucoseRules.trend(atEdge, at: Self.base) == .steady)
        let outside = [GlucosePoint(time: Self.at(-30, seconds: -0.001), mmol: 5.0, provenance: .cgm, seq: nil), Self.cgm(-5, 5.0), Self.cgm(0, 5.0)]
        #expect(GlucoseRules.trend(outside, at: Self.base) == nil)
        // A reading after the instant does not count.
        let after = [Self.cgm(-10, 5.0), Self.cgm(0, 5.0), Self.cgm(1, 9.0)]
        #expect(GlucoseRules.trend(after, at: Self.base) == .steady)
    }

    @Test func bglReadingsGiveTheTrendWhenCgmReadingsCannot() {
        let points = [Self.cgm(-5, 9.0), Self.bgl(-20, 5.0), Self.bgl(0, 7.0), Self.cgm(0, 9.0)]
        #expect(GlucoseRules.trend(points, at: Self.base) == .risingSlowly)
        #expect(Self.trend(change: -2, provenance: .bgl) == .fallingFast)
    }

    @Test func cgmReadingsGiveTheTrendWhenTheyCan() {
        let points = [Self.cgm(-10, 5.0), Self.cgm(0, 5.0), Self.bgl(-20, 5.0), Self.bgl(0, 9.0)]
        #expect(GlucoseRules.trend(points, at: Self.base) == .steady)
    }

    @Test func provenancesAreNeverMixed() {
        // Together these would span 20 minutes; neither provenance does on its own.
        let points = [Self.cgm(-20, 5.0), Self.bgl(0, 9.0)]
        #expect(GlucoseRules.trend(points, at: Self.base) == nil)
        let short = [Self.cgm(-20, 5.0), Self.cgm(-15, 5.0), Self.bgl(-5, 9.0), Self.bgl(0, 9.0)]
        #expect(GlucoseRules.trend(short, at: Self.base) == nil)
    }

    @Test(arguments: 0..<200)
    func aConstantOffsetLeavesTheTrendTheSame(seed: Int) {
        var random = SplitMix64(seed: UInt64(seed))
        let points = Self.randomPoints(using: &random)
        let offset = Double(Int.random(in: -10...50, using: &random)) / 10
        let shifted = points.map {
            GlucosePoint(time: $0.time, mmol: (($0.mmol + offset) * 10).rounded() / 10, provenance: $0.provenance, seq: $0.seq)
        }
        let instant = Self.at(Double(Int.random(in: 0...120, using: &random)))
        #expect(GlucoseRules.trend(shifted, at: instant) == GlucoseRules.trend(points, at: instant), "seed \(seed)")
    }

    // MARK: Status (9.3)

    @Test func aValueEqualToEitherBoundIsInRange() {
        let range = TargetRange(lower: 3.9, upper: 10.0)
        #expect(GlucoseRules.status(3.9, in: range) == .inRange)
        #expect(GlucoseRules.status(10.0, in: range) == .inRange)
        #expect(GlucoseRules.status(39.0 / 10, in: range) == .inRange)
        #expect(GlucoseRules.status(6.5, in: range) == .inRange)
    }

    @Test func belowTheLowerBoundIsLowAndAboveTheUpperIsHigh() {
        let range = TargetRange(lower: 3.9, upper: 10.0)
        #expect(GlucoseRules.status(3.8, in: range) == .low)
        #expect(GlucoseRules.status(10.1, in: range) == .high)
    }

    // MARK: Helpers

    /// Up to 40 readings of either provenance over two hours, values to one decimal place, times
    /// to the second, in random order.
    static func randomPoints(using random: inout SplitMix64) -> [GlucosePoint] {
        (0..<Int.random(in: 0...40, using: &random)).map { _ in
            GlucosePoint(
                time: at(0, seconds: Double(Int.random(in: 0...(120 * 60), using: &random))),
                mmol: Double(Int.random(in: 22...250, using: &random)) / 10,
                provenance: Bool.random(using: &random) ? .cgm : .bgl,
                seq: nil
            )
        }
    }
}

/// A seeded generator, so a failing property case can be replayed from its seed.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
