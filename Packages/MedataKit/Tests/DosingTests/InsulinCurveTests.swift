import Testing
@testable import Dosing

/// The fraction of a bolus remaining (dosing 5.1, 5.2).
struct InsulinCurveTests {
    @Test(arguments: [(30, 0.930), (75, 0.694), (120, 0.450), (180, 0.208), (240, 0.073), (300, 0.014)] as [(Double, Double)])
    func theSixCheckValuesHoldWithinAThousandth(minutes: Double, fraction: Double) {
        #expect(abs(InsulinCurve.fractionRemaining(minutes: minutes) - fraction) <= 0.001)
    }

    @Test(arguments: [0, -0.001, -30, -1000] as [Double])
    func allOfABolusRemainsAtAndBeforeItsTime(minutes: Double) {
        #expect(InsulinCurve.fractionRemaining(minutes: minutes) == 1)
    }

    @Test(arguments: [360, 360.001, 1000] as [Double])
    func noneRemainsFrom360Minutes(minutes: Double) {
        #expect(InsulinCurve.fractionRemaining(minutes: minutes) == 0)
    }

    @Test func theFractionNeverRises() {
        let fractions = (0...360).map { InsulinCurve.fractionRemaining(minutes: Double($0)) }
        #expect(zip(fractions, fractions.dropFirst()).allSatisfy { $0 >= $1 })
        #expect(fractions.allSatisfy { 0...1 ~= $0 })
    }

    /// The even fall the Graph shades for a basal dose (records 11.5).
    @Test(arguments: [(-1, 1), (0, 1), (360, 0.75), (720, 0.5), (1440, 0), (1441, 0)] as [(Double, Double)])
    func aBasalDoseFallsEvenlyOver24Hours(minutes: Double, fraction: Double) {
        #expect(BasalFall.fractionRemaining(minutes: minutes) == fraction)
    }
}
