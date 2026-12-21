import Testing
@testable import Dosing

/// The fraction of a bolus remaining (dosing 5.1, 5.2).
struct InsulinCurveTests {
    @Test(arguments: [(30.0, 0.930), (75, 0.694), (120, 0.450), (180, 0.208), (240, 0.073), (300, 0.014)])
    func theFractionRemainingMatchesTheCheckValuesWithinAThousandth(minutes: Double, fraction: Double) {
        #expect(abs(InsulinCurve.fractionRemaining(minutes: minutes) - fraction) < 0.001)
    }

    @Test(arguments: [0.0, -1, -600])
    func allOfABolusRemainsAtAndBeforeItsTime(minutes: Double) {
        #expect(InsulinCurve.fractionRemaining(minutes: minutes) == 1)
    }

    @Test(arguments: [360.0, 361, 10_000])
    func noneRemainsAtAndAfter360Minutes(minutes: Double) {
        #expect(InsulinCurve.fractionRemaining(minutes: minutes) == 0)
    }

    @Test func theFractionNeverRisesFrom0To360Minutes() {
        var last = 1.0
        for minute in 0...360 {
            let fraction = InsulinCurve.fractionRemaining(minutes: Double(minute))
            #expect(fraction <= last, "\(minute)")
            #expect(fraction >= 0)
            last = fraction
        }
    }
}
