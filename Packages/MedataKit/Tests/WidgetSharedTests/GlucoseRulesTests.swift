import Foundation
import Testing
@testable import WidgetShared

/// The rules every surface and calculation shares (glucose 1.3, 2.1, 2.3, 8.1, 8.4–8.6, 9.3).
struct GlucoseRulesTests {
    // MARK: Unit conversion (1.3)

    @Test(arguments: [
        (100.0, 5.5), (18.0182, 1.0), (180.182, 10.0), (72.0, 4.0), (70.0, 3.9),
        // Either side of the boundary between 5.0 and 5.1, which is 90.992 mg/dL.
        (90.9, 5.0), (91.0, 5.1),
        // Either side of the boundary between 3.9 and 4.0, which is 71.172 mg/dL.
        (71.1, 3.9), (71.2, 4.0),
    ])
    func milligramsPerDecilitreAreDividedAndRoundedToOneDecimalPlace(mgPerDl: Double, mmol: Double) {
        #expect(GlucoseRules.mmol(fromMgPerDl: mgPerDl) == mmol)
    }

    /// A value exactly half way between two tenths goes away from zero.
    @Test func aValueHalfWayBetweenTwoTenthsRoundsUp() {
        #expect(GlucoseRules.mmol(fromMgPerDl: 0.25 * 18.0182) == 0.3)
    }

    // MARK: Minute (2.1)

    @Test(arguments: [
        (0.0, 0), (29.999, 0), (30.0, 1), (59.999, 1), (60.0, 1), (89.999, 1), (90.0, 2), (-30.0, 0), (-30.001, -1),
    ])
    func aReadingBelongsToTheNearestMinuteAndToTheLaterWhenExactlyBetween(seconds: Double, offset: Int64) {
        let minute = GlucoseRules.minute(of: base + seconds)
        #expect(minute == GlucoseRules.minute(of: base) + offset)
    }

    @Test func theMinuteIsCountedFrom1970() {
        #expect(GlucoseRules.minute(of: Date(timeIntervalSince1970: 0)) == 0)
        #expect(GlucoseRules.minute(of: base) == 30_000_000)
    }

    // MARK: Comparison of values (2.3)

    @Test func valuesCompareInWholeTenths() {
        #expect(GlucoseRules.tenths(6.2) == 62)
        #expect(GlucoseRules.tenths(5.6) - GlucoseRules.tenths(5.3) == 3)
        #expect(GlucoseRules.tenths(0.1 + 0.2) == 3)
    }

    // MARK: Current glucose (8.1)

    @Test(arguments: [5, 10, 15, 20, 25, 30])
    func aBglReadingInsideTheHoldWindowIsCurrentOverALaterCgmReading(hold: Int) {
        let meter = bgl(7.0, at: base)
        let points = [meter, cgm(6.0, at: base + minutes(1))]
        let window = minutes(Double(hold))
        // The window's last instant still holds the reading.
        #expect(GlucoseRules.current(points, holdWindow: window, at: base + window) == meter)
        #expect(GlucoseRules.current(points, holdWindow: window, at: base + minutes(2)) == meter)
    }

    @Test(arguments: [5, 10, 15, 20, 25, 30])
    func aBglReadingJustOutsideTheHoldWindowGivesWayToTheLatestReading(hold: Int) {
        let sensor = cgm(6.0, at: base + minutes(1))
        let points = [bgl(7.0, at: base), sensor]
        let window = minutes(Double(hold))
        #expect(GlucoseRules.current(points, holdWindow: window, at: base + window + 0.001) == sensor)
    }

    @Test func theLatestBglReadingInTheWindowIsTheOneHeld() {
        let later = bgl(7.4, at: base + minutes(3))
        let points = [bgl(7.0, at: base), later, cgm(6.0, at: base + minutes(4))]
        #expect(GlucoseRules.current(points, holdWindow: minutes(15), at: base + minutes(5)) == later)
    }

    @Test func withNoBglReadingHeldTheLatestOfEitherProvenanceIsCurrent() {
        let old = bgl(7.0, at: base - minutes(60))
        let sensor = cgm(6.0, at: base - minutes(40))
        #expect(GlucoseRules.current([old, sensor], holdWindow: minutes(15), at: base) == sensor)
        // An old `bgl` reading is current when nothing is later, however old it is.
        #expect(GlucoseRules.current([old], holdWindow: minutes(15), at: base) == old)
    }

    @Test func aReadingTimedAfterTheInstantDoesNotCount() {
        let sensor = cgm(6.0, at: base)
        let points = [sensor, cgm(9.0, at: base + 0.001), bgl(9.5, at: base + minutes(1))]
        #expect(GlucoseRules.current(points, holdWindow: minutes(15), at: base) == sensor)
        #expect(GlucoseRules.current([bgl(9.5, at: base + minutes(1))], holdWindow: minutes(15), at: base) == nil)
    }

    @Test func aReadingTimedAtTheInstantCounts() {
        let sensor = cgm(6.0, at: base)
        #expect(GlucoseRules.current([sensor], holdWindow: minutes(15), at: base) == sensor)
    }

    @Test func withNoReadingCurrentGlucoseIsAbsent() {
        #expect(GlucoseRules.current([], holdWindow: minutes(15), at: base) == nil)
    }

    @Test func theOrderOfThePointsDoesNotMatter() {
        var generator = Seeded(7)
        for _ in 0..<200 {
            let points = randomPoints(12, using: &generator)
            let instant = base + Double(Int.random(in: -3600...3600, using: &generator))
            let expected = GlucoseRules.current(points, holdWindow: minutes(15), at: instant)
            #expect(GlucoseRules.current(points.shuffled(using: &generator), holdWindow: minutes(15), at: instant) == expected)
        }
    }

    /// Property: the result is never timed after the instant, and a point timed after the instant never alters it.
    @Test func currentGlucoseNeverComesFromAfterTheInstant() {
        var generator = Seeded(1)
        for _ in 0..<500 {
            let points = randomPoints(Int.random(in: 0...12, using: &generator), using: &generator)
            let instant = base + Double(Int.random(in: -3600...3600, using: &generator))
            let hold = minutes(Double(Int.random(in: 1...6, using: &generator) * 5))
            let current = GlucoseRules.current(points, holdWindow: hold, at: instant)
            if let current {
                #expect(current.time <= instant)
            }
            let future = GlucosePoint(
                time: instant + Double(Int.random(in: 1...3600, using: &generator)), mmol: 12.3,
                provenance: Bool.random(using: &generator) ? .cgm : .bgl, seq: 999
            )
            #expect(GlucoseRules.current(points + [future], holdWindow: hold, at: instant) == current)
            #expect(GlucoseRules.trend(points + [future], at: instant) == GlucoseRules.trend(points, at: instant))
        }
    }

    // MARK: Trend (8.5, 8.6)

    /// Two `cgm` readings ten minutes apart whose slope is `slope` mmol/L per minute.
    private func pair(slope: Double) -> [GlucosePoint] {
        [cgm(8.0, at: base - minutes(10)), cgm(8.0 + slope * 10, at: base)]
    }

    @Test(arguments: [
        (0.0, Trend.steady), (0.055, .steady), (0.057, .risingSlowly), (0.110, .risingSlowly), (0.112, .rising),
        (0.165, .rising), (0.167, .risingFast), (0.5, .risingFast),
        (-0.055, .steady), (-0.057, .fallingSlowly), (-0.110, .fallingSlowly), (-0.112, .falling),
        (-0.165, .falling), (-0.167, .fallingFast), (-0.5, .fallingFast),
    ])
    func theSlopeGivesOneOfSevenStates(slope: Double, expected: Trend) {
        #expect(GlucoseRules.trend(pair(slope: slope), at: base) == expected)
    }

    /// A change of 0.56 over ten minutes is a slope of 0.056, in the state above it (8.6). Rising
    /// from 8.0 to 9.11, the fit gives a few units in the last place less than 0.111.
    @Test(arguments: [
        (0.56, Trend.risingSlowly), (1.11, .rising), (1.66, .risingFast),
        (-0.56, .fallingSlowly), (-1.11, .falling), (-1.66, .fallingFast),
    ])
    func aSlopeEqualToAThresholdIsInTheStateAboveIt(change: Double, expected: Trend) {
        let points = [cgm(8.0, at: base - minutes(10)), cgm(8.0 + change, at: base)]
        #expect(GlucoseRules.trend(points, at: base) == expected)
    }

    @Test func theSlopeIsTheLeastSquaresFitOfEveryReadingInTheWindow() {
        // 8.0, 8.5, 10.5 at 0, 10 and 20 minutes: the fitted slope is 0.125, while the last two alone give 0.2.
        let points = [cgm(8.0, at: base - minutes(20)), cgm(8.5, at: base - minutes(10)), cgm(10.5, at: base)]
        #expect(GlucoseRules.trend(points, at: base) == .rising)
    }

    @Test func fewerThanTwoReadingsGiveNoTrend() {
        #expect(GlucoseRules.trend([], at: base) == nil)
        #expect(GlucoseRules.trend([cgm(6.0, at: base)], at: base) == nil)
    }

    @Test func aSpanUnderTenMinutesGivesNoTrend() {
        let short = [cgm(6.0, at: base - minutes(10) + 0.001), cgm(7.0, at: base)]
        #expect(GlucoseRules.trend(short, at: base) == nil)
        let exact = [cgm(6.0, at: base - minutes(10)), cgm(7.0, at: base)]
        #expect(GlucoseRules.trend(exact, at: base) == .risingSlowly)
    }

    @Test func onlyTheThirtyMinutesBeforeTheInstantCount() {
        let edge = [cgm(6.0, at: base - minutes(30)), cgm(9.0, at: base - minutes(20))]
        #expect(GlucoseRules.trend(edge, at: base) == .risingFast)
        // A millisecond later the first reading has left the window, and one reading is no trend.
        #expect(GlucoseRules.trend(edge, at: base + 0.001) == nil)
    }

    @Test func bglReadingsGiveTheTrendWhenCgmReadingsCannot() {
        let points = [
            cgm(6.0, at: base - minutes(5)), cgm(9.0, at: base),
            bgl(9.0, at: base - minutes(20)), bgl(7.0, at: base - minutes(5)),
        ]
        // The `cgm` pair spans five minutes; the `bgl` pair falls 2.0 in fifteen.
        #expect(GlucoseRules.trend(points, at: base) == .falling)
    }

    @Test func theTwoProvenancesAreNeverMixed() {
        // Each provenance alone has one reading; together they would span ten minutes.
        #expect(GlucoseRules.trend([cgm(6.0, at: base - minutes(10)), bgl(9.0, at: base)], at: base) == nil)
        // Sufficient `cgm` readings are used alone: the falling `bgl` readings change nothing.
        let rising = [cgm(6.0, at: base - minutes(10)), cgm(8.0, at: base)]
        let falling = [bgl(12.0, at: base - minutes(12)), bgl(4.0, at: base - minutes(1))]
        #expect(GlucoseRules.trend(rising + falling, at: base) == GlucoseRules.trend(rising, at: base))
    }

    /// Property: a constant offset added to every value leaves the trend the same.
    @Test func aConstantOffsetLeavesTheTrendTheSame() {
        var generator = Seeded(2)
        for _ in 0..<500 {
            let points = randomPoints(Int.random(in: 0...12, using: &generator), using: &generator)
            let instant = base + Double(Int.random(in: -3600...3600, using: &generator))
            let offset = Double(Int.random(in: -15...100, using: &generator)) / 10
            let moved = points.map { GlucosePoint(time: $0.time, mmol: $0.mmol + offset, provenance: $0.provenance, seq: $0.seq) }
            #expect(GlucoseRules.trend(moved, at: instant) == GlucoseRules.trend(points, at: instant))
        }
    }

    // MARK: Status (9.3)

    @Test func aValueEqualToEitherBoundIsInRange() {
        let range = TargetRange(lower: 3.9, upper: 10.0)
        #expect(GlucoseRules.status(3.9, in: range) == .inRange)
        #expect(GlucoseRules.status(10.0, in: range) == .inRange)
        #expect(GlucoseRules.status(3.8, in: range) == .low)
        #expect(GlucoseRules.status(10.1, in: range) == .high)
        #expect(GlucoseRules.status(6.0, in: range) == .inRange)
    }

    // MARK: Current glucose with its trend (8.3)

    @Test func currentGlucoseCarriesThePointAndTheTrendOfTheSameInstant() {
        let points = [cgm(6.0, at: base - minutes(10)), cgm(8.0, at: base)]
        let current = GlucoseRules.currentGlucose(points, holdWindow: minutes(15), at: base)
        #expect(current == CurrentGlucose(point: points[1], trend: .risingFast))
        #expect(GlucoseRules.currentGlucose([], holdWindow: minutes(15), at: base) == nil)
    }
}
