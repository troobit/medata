import Testing
@testable import Dosing

/// Fixed-point arithmetic and its two rounding steps (dosing 1.1, 1.2).
struct TenthsTests {
    @Test(arguments: [
        (1, 2, 1), (-1, 2, -1), (3, 2, 2), (-3, 2, -2), (5, 10, 1), (-5, 10, -1), (4, 10, 0), (-4, 10, 0), (25, 10, 3), (-25, 10, -3),
        (7, 3, 2), (8, 3, 3), (-7, 3, -2), (-8, 3, -3), (0, 7, 0), (12, 4, 3), (-12, 4, -3), (6000, 50, 120),
    ])
    func aQuotientIsRoundedHalfAwayFromZero(numerator: Int, denominator: Int, quotient: Int) {
        #expect(roundedQuotient(numerator, denominator) == quotient)
    }

    @Test(arguments: [(0.05, 1), (-0.05, -1), (0.04, 0), (-0.04, 0), (1.7992, 18), (0.8996, 9), (0, 0), (12, 120)] as [(Double, Int)])
    func aSumInUnitsIsRoundedToTenths(units: Double, raw: Int) {
        #expect(tenths(units) == Tenths(raw: raw))
    }

    @Test(arguments: [(35, 4), (4, 0), (0, 0), (5, 1), (34, 3), (113, 11), (609, 61)])
    func aResultIsRoundedOnceToWholeUnits(raw: Int, units: Int) {
        #expect(wholeUnits(Tenths(raw: raw)) == units)
    }

    @Test(arguments: [(113, "11.3"), (0, "0.0"), (5, "0.5"), (-5, "−0.5"), (-120, "−12.0"), (6000, "600.0")])
    func tenthsAreShownToOneDecimalPlace(raw: Int, text: String) {
        #expect(Tenths(raw: raw).text == text)
    }

    @Test func tenthsCompareByTheirCount() {
        #expect(Tenths(raw: -1) < Tenths(raw: 0))
        #expect(max(Tenths(raw: 12), Tenths(raw: 9)) == Tenths(raw: 12))
    }
}
