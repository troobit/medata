import Foundation
import Testing
@testable import Dosing

/// The fixed-point arithmetic and its two rounding steps (dosing 1.1, 1.2).
struct TenthsTests {
    @Test(arguments: [
        (5, 10, 1), (-5, 10, -1), (15, 10, 2), (-15, 10, -2), (4, 10, 0), (-4, 10, 0), (14, 10, 1), (-14, 10, -1),
        (1, 2, 1), (-1, 2, -1), (0, 7, 0), (6000, 50, 120), (350, 25, 14), (25, 100, 0), (50, 100, 1), (-50, 100, -1),
    ])
    func aQuotientIsRoundedToTheNearestIntegerHalfAwayFromZero(n: Int, d: Int, quotient: Int) {
        #expect(roundedQuotient(n, d) == quotient)
    }

    @Test(arguments: [(0.05, 1), (-0.05, -1), (0.04, 0), (-0.04, 0), (1.7992, 18), (0.8996, 9), (0.0, 0), (-1.25, -13)])
    func aSumInUnitsIsRoundedToTenthsHalfAwayFromZero(units: Double, raw: Int) {
        #expect(tenths(units) == Tenths(raw: raw))
    }

    @Test(arguments: [(35, 4), (4, 0), (5, 1), (34, 3), (0, 0), (113, 11), (605, 61)])
    func tenthsAreRoundedOnceToWholeUnits(raw: Int, units: Int) {
        #expect(wholeUnits(Tenths(raw: raw)) == units)
    }

    @Test func tenthsReadToOneDecimalPlace() {
        #expect(Tenths(raw: 120).description == "12.0")
        #expect(Tenths(raw: -14).description == "−1.4")
        #expect(Tenths(raw: -4).description == "−0.4")
        #expect(Tenths(raw: 0).description == "0.0")
    }

    @Test func tenthsAreStoredAsTheBareCount() throws {
        #expect(String(decoding: try JSONEncoder().encode([Tenths(raw: 120)]), as: UTF8.self) == "[120]")
        #expect(try JSONDecoder().decode([Tenths].self, from: Data("[-14]".utf8)) == [Tenths(raw: -14)])
    }
}

/// The four bands and the band of an instant (dosing 2.1, 2.2).
struct BandTests {
    /// 2027-01-15 00:00:00 UTC.
    private static let midnight = Date(timeIntervalSince1970: 1_799_971_200)

    private func band(hour: Int, minute: Int, offset: Int = 0) -> Band {
        Band(LocalInstant(Self.midnight + Double(hour * 60 + minute - offset) * 60, utcOffsetMinutes: offset))
    }

    @Test(arguments: [(0, Band.overnight, Band.dinner), (6, .breakfast, .overnight), (11, .lunch, .breakfast), (16, .dinner, .lunch)])
    func aBoundaryHourBelongsToTheBandItStartsAndTheMinuteBeforeToTheBandBefore(hour: Int, starts: Band, before: Band) {
        #expect(band(hour: hour, minute: 0) == starts)
        #expect(band(hour: (hour + 23) % 24, minute: 59) == before)
        // The same local times in a zone east and a zone west of UTC.
        for offset in [330, -480] {
            #expect(band(hour: hour, minute: 0, offset: offset) == starts)
            #expect(band(hour: (hour + 23) % 24, minute: 59, offset: offset) == before)
        }
    }

    @Test func theSameInstantWithTwoOffsetsGivesTwoBands() {
        let instant = Self.midnight + 10 * 3600   // 10:00 UTC
        #expect(Band(LocalInstant(instant, utcOffsetMinutes: 0)) == .breakfast)
        #expect(Band(LocalInstant(instant, utcOffsetMinutes: 120)) == .lunch)
        #expect(Band(LocalInstant(instant, utcOffsetMinutes: -300)) == .overnight)
        #expect(Band(LocalInstant(instant, utcOffsetMinutes: 600)) == .dinner)
    }

    @Test func theOffsetOfAZoneIsTheOneItHasAtTheInstant() throws {
        let dublin = try #require(TimeZone(identifier: "Europe/Dublin"))
        #expect(LocalInstant(Self.midnight, in: dublin).utcOffsetMinutes == 0)
        #expect(LocalInstant(Self.midnight + 180 * 86400, in: dublin).utcOffsetMinutes == 60)
    }

    @Test func aBandNotSetHasTenGramsAUnitAndBreakfastFive() {
        #expect(Band.defaultRatio == [
            .overnight: Tenths(raw: 100), .breakfast: Tenths(raw: 50), .lunch: Tenths(raw: 100), .dinner: Tenths(raw: 100),
        ])
    }
}
