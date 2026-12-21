import Foundation
import Testing
@testable import WidgetShared

/// What Home and every widget layout draw (glucose 1.5, 8.6, 10.1, 10.3, 11.1, 11.3).
struct GlucoseDisplayTests {
    private let target = TargetRange(lower: 3.9, upper: 10.0)

    @Test func noReadingGivesTheDashAlone() {
        let display = GlucoseDisplay(nil, target: target)
        #expect(display.value == "—")
        #expect(display.provenance == nil)
        #expect(display.time == nil)
        #expect(display.trendSymbol == nil)
        #expect(display.status == nil)
    }

    @Test(arguments: [0.0, 60.0, 3600.0, 2_592_000.0] as [Double])
    func aReadingOfAnyAgeKeepsItsValueProvenanceAndStatus(age: Double) {
        let point = bgl(11.2, at: base - age)
        let display = GlucoseDisplay(CurrentGlucose(point: point, trend: nil), target: target)
        #expect(display.value == "11.2")
        #expect(display.provenance == "bgl")
        #expect(display.status == .high)
        // The reading's time, not a formatted age (8.4).
        #expect(display.time == point.time)
    }

    @Test(arguments: [(6.0, "6.0"), (6.26, "6.3"), (12.0, "12.0"), (3.94, "3.9"), (10.0, "10.0")])
    func theValueTextHasOneDecimalPlace(mmol: Double, text: String) {
        #expect(GlucoseDisplay(CurrentGlucose(point: cgm(mmol, at: base), trend: nil), target: target).value == text)
    }

    @Test func theProvenanceTextIsAsStored() {
        #expect(GlucoseDisplay(CurrentGlucose(point: cgm(6.0, at: base), trend: nil), target: target).provenance == "cgm")
        #expect(GlucoseDisplay(CurrentGlucose(point: bgl(6.0, at: base), trend: nil), target: target).provenance == "bgl")
    }

    @Test func theStatusIsTheReadingsAgainstTheTarget() {
        func status(_ mmol: Double) -> GlucoseStatus? {
            GlucoseDisplay(CurrentGlucose(point: cgm(mmol, at: base), trend: nil), target: target).status
        }
        #expect(status(3.8) == .low)
        #expect(status(3.9) == .inRange)
        #expect(status(10.0) == .inRange)
        #expect(status(10.1) == .high)
    }

    @Test(arguments: [
        (Trend.fallingFast, "arrow.down.to.line"), (.falling, "arrow.down"), (.fallingSlowly, "arrow.down.right"),
        (.steady, "arrow.right"), (.risingSlowly, "arrow.up.right"), (.rising, "arrow.up"), (.risingFast, "arrow.up.to.line"),
    ])
    func eachTrendStateHasItsSymbol(trend: Trend, symbol: String) {
        let display = GlucoseDisplay(CurrentGlucose(point: cgm(6.0, at: base), trend: trend), target: target)
        #expect(display.trendSymbol == symbol)
    }

    @Test func theSevenSymbolsAreDistinctAndAnAbsentTrendHasNone() {
        #expect(Set(Trend.allCases.map(GlucoseDisplay.symbol(for:))).count == 7)
        #expect(GlucoseDisplay(CurrentGlucose(point: cgm(6.0, at: base), trend: nil), target: target).trendSymbol == nil)
    }
}

/// The arrow has no words, so VoiceOver reads the state's name from requirement 8.6.
struct GlucoseDisplayTrendNameTests {
    @Test func eachTrendStateHasItsNameAndAnAbsentTrendHasNone() {
        let names = Trend.allCases.map(GlucoseDisplay.name(for:))
        #expect(names == ["Falling fast", "Falling", "Falling slowly", "Steady", "Rising slowly", "Rising", "Rising fast"])

        let point = GlucosePoint(time: Date(timeIntervalSince1970: 1_800_000_000), mmol: 6.0, provenance: .cgm, seq: 1)
        let target = TargetRange(lower: 3.9, upper: 10.0)
        #expect(GlucoseDisplay(CurrentGlucose(point: point, trend: .rising), target: target).trendName == "Rising")
        #expect(GlucoseDisplay(CurrentGlucose(point: point, trend: nil), target: target).trendName == nil)
        #expect(GlucoseDisplay(nil, target: target).trendName == nil)
    }
}
