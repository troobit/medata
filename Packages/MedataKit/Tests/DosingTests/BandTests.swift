import Foundation
import Testing
@testable import Dosing

/// The four bands and the band of a time where it was recorded (dosing 2.1, 2.2, 2.4).
struct BandTests {
    /// 2027-01-15 at a time of day in UTC.
    private func utc(_ hour: Int, _ minute: Int, offset: Int = 0) -> LocalInstant {
        LocalInstant(base + Double((hour - 8) * 3600 + minute * 60), utcOffsetMinutes: offset)
    }

    @Test(arguments: [
        (0, 0, Band.overnight), (5, 59, .overnight), (6, 0, .breakfast), (10, 59, .breakfast), (11, 0, .lunch), (15, 59, .lunch),
        (16, 0, .dinner), (23, 59, .dinner),
    ])
    func aBoundaryHourBelongsToTheBandItStarts(hour: Int, minute: Int, band: Band) {
        #expect(Band(utc(hour, minute)) == band)
        #expect(utc(hour, minute).minuteOfDay == hour * 60 + minute)
    }

    @Test func theLastMillisecondOfAMinuteIsInThatMinute() {
        #expect(Band(LocalInstant(utc(6, 0).instant - 0.001, utcOffsetMinutes: 0)) == .overnight)
    }

    @Test func oneInstantWithTwoOffsetsIsInTwoBands() {
        #expect(Band(utc(10, 30)) == .breakfast)
        #expect(Band(utc(10, 30, offset: 60)) == .lunch)
        // Before and after midnight of the UTC day.
        #expect(Band(utc(0, 30, offset: -60)) == .dinner)
        #expect(Band(utc(23, 30, offset: 330)) == .overnight)
    }

    @Test func aTimeBefore1970HasItsLocalTimeToo() {
        #expect(LocalInstant(Date(timeIntervalSince1970: -60), utcOffsetMinutes: 0).minuteOfDay == 1439)
    }

    /// What is calculated from is what is stored: whole milliseconds.
    @Test func aLocalInstantHoldsWholeMilliseconds() {
        #expect(LocalInstant(base + 0.0004, utcOffsetMinutes: 0) == LocalInstant(base, utcOffsetMinutes: 0))
        #expect(LocalInstant(base + 0.0014, utcOffsetMinutes: 0) == LocalInstant(base + 0.001, utcOffsetMinutes: 0))
    }

    @Test func breakfastStartsAtFiveGramsAUnitAndTheOthersAtTen() {
        #expect(Band.allCases.map(\.defaultRatio.raw) == [100, 50, 100, 100])
    }
}
