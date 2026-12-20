import Foundation
import Testing
@testable import WidgetShared
#if canImport(AppKit)
import AppKit
#endif

/// What Home and every widget layout draw (glucose 10.1, 10.3, 11.1, 11.3), and the widget
/// timeline's entries (11.4).
struct GlucoseDisplayTests {
    typealias Rules = GlucoseRulesTests

    static let range = TargetRange(lower: 3.9, upper: 10.0)

    // MARK: GlucoseDisplay

    @Test func noReadingIsADashAlone() {
        let display = GlucoseDisplay(nil, target: Self.range)
        #expect(display.value == "—")
        #expect(display.provenance == nil)
        #expect(display.time == nil)
        #expect(display.trendSymbol == nil)
        #expect(display.trendName == nil)
        #expect(display.status == nil)
    }

    @Test func aReadingOfAnyAgeKeepsValueProvenanceAndStatus() {
        // A reading two years old is drawn as a new one is; the age says how old it is.
        let old = GlucosePoint(time: Rules.at(-2 * 365 * 24 * 60), mmol: 12.4, provenance: .bgl, seq: 7)
        let display = GlucoseDisplay(CurrentGlucose(point: old, trend: nil), target: Self.range)
        #expect(display.value == "12.4")
        #expect(display.provenance == "bgl")
        #expect(display.time == old.time)
        #expect(display.status == .high)
        #expect(display.trendSymbol == nil)
    }

    @Test(arguments: [(5.0, "5.0"), (3.9, "3.9"), (10.0, "10.0"), (22.2, "22.2"), (1.0, "1.0")])
    func theValueHasOneDecimalPlace(mmol: Double, text: String) {
        let point = GlucosePoint(time: Rules.base, mmol: mmol, provenance: .cgm, seq: nil)
        #expect(GlucoseDisplay(CurrentGlucose(point: point, trend: nil), target: Self.range).value == text)
    }

    @Test func theProvenanceIsShownAsStored() {
        for provenance in [Provenance.cgm, .bgl] {
            let point = GlucosePoint(time: Rules.base, mmol: 6.0, provenance: provenance, seq: nil)
            #expect(GlucoseDisplay(CurrentGlucose(point: point, trend: nil), target: Self.range).provenance == provenance.rawValue)
        }
    }

    @Test(arguments: [(3.8, GlucoseStatus.low), (3.9, .inRange), (10.0, .inRange), (10.1, .high)])
    func theStatusIsTheReadingsAgainstTheRange(mmol: Double, status: GlucoseStatus) {
        let point = GlucosePoint(time: Rules.base, mmol: mmol, provenance: .cgm, seq: nil)
        #expect(GlucoseDisplay(CurrentGlucose(point: point, trend: nil), target: Self.range).status == status)
    }

    @Test func eachTrendStateHasItsOwnSymbol() {
        let symbols = Trend.allCases.map(GlucoseDisplay.symbol)
        #expect(symbols == [
            "arrow.down.to.line", "arrow.down", "arrow.down.right", "arrow.right", "arrow.up.right", "arrow.up",
            "arrow.up.to.line",
        ])
        for trend in Trend.allCases {
            let point = GlucosePoint(time: Rules.base, mmol: 6.0, provenance: .cgm, seq: nil)
            #expect(GlucoseDisplay(CurrentGlucose(point: point, trend: trend), target: Self.range).trendSymbol == GlucoseDisplay.symbol(trend))
        }
    }

    /// What VoiceOver says for the arrow: the state's name from the table of 8.6.
    @Test func eachTrendStateHasItsSpokenName() {
        let names = Trend.allCases.map(GlucoseDisplay.name)
        #expect(names == ["Falling fast", "Falling", "Falling slowly", "Steady", "Rising slowly", "Rising", "Rising fast"])
        for trend in Trend.allCases {
            let point = GlucosePoint(time: Rules.base, mmol: 6.0, provenance: .cgm, seq: nil)
            #expect(GlucoseDisplay(CurrentGlucose(point: point, trend: trend), target: Self.range).trendName == GlucoseDisplay.name(trend))
        }
        let point = GlucosePoint(time: Rules.base, mmol: 6.0, provenance: .cgm, seq: nil)
        #expect(GlucoseDisplay(CurrentGlucose(point: point, trend: nil), target: Self.range).trendName == nil)
        #expect(GlucoseDisplay(nil, target: Self.range).trendName == nil)
    }

    #if canImport(AppKit)
    @Test func everyTrendSymbolIsInTheSystemCatalogue() {
        for trend in Trend.allCases {
            let name = GlucoseDisplay.symbol(trend)
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
        }
    }
    #endif

    // MARK: TimelinePlan

    static let settings = TimelinePlan.Settings(holdWindowMinutes: 15, target: range)
    /// Twenty seconds past a whole minute, so the plan has to find the whole minutes itself.
    static let now = Rules.at(0, seconds: 20)

    @Test func theFirstEntryIsNow() {
        let entries = TimelinePlan.entries(points: [Rules.cgm(-1, 6.0)], settings: Self.settings, now: Self.now, chart: false)
        #expect(entries.first?.date == Self.now)
    }

    @Test func anEntryAtTheHoldWindowsEndSwitchesFromTheBglToTheLaterCgm() throws {
        let points = [Rules.bgl(-5, 5.0), Rules.cgm(-1, 8.0), Rules.cgm(0, 8.1)]
        let entries = TimelinePlan.entries(points: points, settings: Self.settings, now: Self.now, chart: false)
        // Held while the reading is at most 15 minutes old: up to minute 10, gone at minute 11.
        let switched = try #require(entries.firstIndex { $0.display.provenance == "cgm" })
        #expect(entries[switched].date == Rules.at(11))
        #expect(entries[switched - 1].display.provenance == "bgl")
        #expect(entries[switched].display.value == "8.1")
    }

    @Test func anEntryWhereTheTrendBecomesAbsent() throws {
        let points = [Rules.cgm(-20, 5.0), Rules.cgm(-10, 6.0), Rules.cgm(0, 7.0)]
        let entries = TimelinePlan.entries(points: points, settings: Self.settings, now: Self.now, chart: false)
        // The reading at -10 leaves the 30-minute window after minute 20; one reading is left.
        let absent = try #require(entries.firstIndex { $0.display.trendSymbol == nil })
        #expect(entries[absent].date == Rules.at(21))
        #expect(entries[absent - 1].display.trendSymbol != nil)
        #expect(entries[absent].display.value == "7.0")
    }

    @Test func anEntryIsMadeOnlyWhereTheDisplayChanges() {
        let entries = TimelinePlan.entries(points: [Rules.cgm(-300, 6.0)], settings: Self.settings, now: Self.now, chart: false)
        #expect(entries.map(\.date) == [Self.now])
        let none = TimelinePlan.entries(points: [], settings: Self.settings, now: Self.now, chart: false)
        #expect(none.map(\.display.value) == ["—"])
    }

    @Test func noEntryIsAfterThirtyOneMinutesWithoutTheChart() {
        let points = [Rules.bgl(-1, 4.0), Rules.cgm(-29, 5.0), Rules.cgm(-15, 6.0), Rules.cgm(-1, 7.0)]
        let entries = TimelinePlan.entries(points: points, settings: Self.settings, now: Self.now, chart: false)
        #expect(entries.count > 1)
        #expect(entries.allSatisfy { $0.date <= Rules.at(31) })
        #expect(entries.allSatisfy { $0.chart.isEmpty })
    }

    @Test func theChartHasAnEntryEveryFiveMinutesForThreeHours() {
        let points = [Rules.cgm(-170, 5.0), Rules.cgm(-60, 6.0), Rules.bgl(-30, 4.0), Rules.cgm(-1, 7.0)]
        let entries = TimelinePlan.entries(points: points, settings: Self.settings, now: Self.now, chart: true)
        let late = entries.filter { $0.date > Rules.at(31) }.map(\.date)
        #expect(late == stride(from: 35, through: 180, by: 5).map { Rules.at(Double($0)) })
        for step in stride(from: 5, through: 180, by: 5) {
            #expect(entries.contains { $0.date == Rules.at(Double(step)) }, "minute \(step)")
        }
        // Each entry's chart is the cgm readings of the three hours before it.
        for entry in entries {
            let expected = points.filter {
                $0.provenance == .cgm && $0.time >= entry.date.addingTimeInterval(-3 * 3600) && $0.time <= entry.date
            }
            #expect(entry.chart == expected, "\(entry.date)")
        }
    }

    @Test(arguments: 0..<100)
    func theDisplayAtEachEntryIsTheRulesAtThatDate(seed: Int) {
        var random = SplitMix64(seed: UInt64(seed))
        let points = Rules.randomPoints(using: &random)
        let settings = TimelinePlan.Settings(holdWindowMinutes: Int.random(in: 1...6, using: &random) * 5, target: Self.range)
        let now = Rules.at(Double(Int.random(in: 0...150, using: &random)), seconds: Double(Int.random(in: 0...59, using: &random)))
        let chart = Bool.random(using: &random)
        let entries = TimelinePlan.entries(points: points, settings: settings, now: now, chart: chart)
        let hold = TimeInterval(settings.holdWindowMinutes * 60)
        for entry in entries {
            let point = GlucoseRules.current(points, holdWindow: hold, at: entry.date)
            let current = point.map { CurrentGlucose(point: $0, trend: GlucoseRules.trend(points, at: entry.date)) }
            #expect(entry.display == GlucoseDisplay(current, target: Self.range), "seed \(seed), \(entry.date)")
        }
        // Between two entries, at every whole minute of the 31, the display is the earlier entry's.
        let minuteStart = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60)
        for minute in 1...31 {
            let date = minuteStart.addingTimeInterval(Double(minute * 60))
            let point = GlucoseRules.current(points, holdWindow: hold, at: date)
            let current = point.map { CurrentGlucose(point: $0, trend: GlucoseRules.trend(points, at: date)) }
            let shown = entries.last { $0.date <= date }
            #expect(shown?.display == GlucoseDisplay(current, target: Self.range), "seed \(seed), minute \(minute)")
        }
    }
}
