import Foundation
import Testing
@testable import WidgetShared

/// The entries a widget's timeline is built from (glucose 11.4).
struct TimelinePlanTests {
    private let settings = TimelinePlan.Settings(holdWindowMinutes: 15, target: TargetRange(lower: 3.9, upper: 10.0))

    private func entries(_ points: [GlucosePoint], now: Date = base, chart: Bool = false) -> [TimelinePlan.Entry] {
        TimelinePlan.entries(points: points, settings: settings, now: now, chart: chart)
    }

    private func display(_ points: [GlucosePoint], at date: Date) -> GlucoseDisplay {
        GlucoseDisplay(GlucoseRules.currentGlucose(points, holdWindow: minutes(15), at: date), target: settings.target)
    }

    @Test func theFirstEntryIsNow() {
        let now = base + 12.5
        let plan = entries([cgm(6.0, at: base)], now: now)
        #expect(plan.map(\.date) == [now])
        #expect(plan[0].display.value == "6.0")
    }

    @Test func withNoReadingThereIsOneEntryShowingTheDash() {
        let plan = entries([])
        #expect(plan.map(\.date) == [base])
        #expect(plan[0].display == GlucoseDisplay(nil, target: settings.target))
    }

    @Test func anEntryAtTheHoldWindowsEndSwitchesBglToTheLaterCgm() {
        // A meter reading five minutes ago, held until ten minutes from now; a sensor reading since.
        let points = [bgl(7.0, at: base - minutes(5)), cgm(6.0, at: base - minutes(1))]
        let plan = entries(points)
        #expect(plan.map(\.date) == [base, base + minutes(11)])
        #expect(plan[0].display.provenance == "bgl")
        #expect(plan[0].display.value == "7.0")
        #expect(plan[1].display.provenance == "cgm")
        #expect(plan[1].display.value == "6.0")
    }

    @Test func anEntryWhereTheTrendBecomesAbsent() {
        // Readings 25 and 5 minutes ago: the first leaves the 30-minute window five minutes from now.
        let points = [cgm(6.0, at: base - minutes(25)), cgm(9.0, at: base - minutes(5))]
        let plan = entries(points)
        #expect(plan.map(\.date) == [base, base + minutes(6)])
        #expect(plan[0].display.trendSymbol == "arrow.up")
        #expect(plan[1].display.trendSymbol == nil)
        #expect(plan[1].display.value == "9.0")
    }

    @Test func anEntryWhereAReadingTimedAheadBecomesCurrent() {
        let plan = entries([cgm(6.0, at: base - minutes(3)), cgm(6.4, at: base + minutes(2))])
        #expect(plan.map(\.date) == [base, base + minutes(2)])
        #expect(plan[1].display.value == "6.4")
    }

    @Test func entriesFallOnWholeMinutes() {
        let now = base + 20
        let plan = entries([bgl(7.0, at: base - minutes(14)), cgm(6.0, at: base - minutes(1))], now: now)
        // The hold ends at one minute past `base`; the next whole minute after it is two past.
        #expect(plan.map(\.date) == [now, base + minutes(2)])
    }

    @Test func noEntryIsLaterThanThirtyOneMinutes() {
        var generator = Seeded(3)
        for _ in 0..<200 {
            let points = randomPoints(10, using: &generator)
            let now = base + Double(Int.random(in: -1800...3600, using: &generator))
            let plan = entries(points.filter { $0.time <= now }, now: now)
            #expect((plan.last?.date ?? now) <= now + minutes(31))
            #expect(plan.first?.date == now)
        }
    }

    @Test func theChartAlsoHasAnEntryEveryFiveMinutesForThreeHours() {
        let points = [bgl(7.0, at: base - minutes(5)), cgm(6.0, at: base - minutes(1))]
        let plan = entries(points, chart: true)
        let fiveMinutes = (0...36).map { base + minutes(Double($0) * 5) }
        #expect(plan.map(\.date) == (fiveMinutes + [base + minutes(11)]).sorted())
        #expect(plan.last?.date == base + minutes(180))
        // Without the chart nothing follows the changes.
        #expect(entries(points).map(\.date) == [base, base + minutes(11)])
    }

    @Test func aChartEntryCarriesTheCgmPointsOfItsThreeHours() {
        let old = cgm(5.0, at: base - minutes(170))
        let recent = cgm(6.0, at: base - minutes(1))
        let ahead = cgm(6.5, at: base + minutes(3))
        let plan = entries([old, bgl(7.0, at: base - minutes(60)), recent, ahead], chart: true)
        #expect(plan[0].chart == [old, recent])
        // Ten minutes on, the oldest is still inside three hours; fifteen minutes on it is not.
        #expect(plan.first { $0.date == base + minutes(10) }?.chart == [old, recent, ahead])
        #expect(plan.first { $0.date == base + minutes(15) }?.chart == [recent, ahead])
        #expect(entries([old, recent]).flatMap(\.chart).isEmpty)
    }

    /// Property: what an entry shows is the rules evaluated at its date, and nothing changes between entries.
    @Test func theDisplayAtEachEntryIsTheRulesAtThatDate() {
        var generator = Seeded(4)
        for _ in 0..<200 {
            let points = randomPoints(10, using: &generator)
            let now = base + Double(Int.random(in: -1800...3600, using: &generator)) + 0.5
            let plan = entries(points, now: now, chart: Bool.random(using: &generator))
            for entry in plan {
                #expect(entry.display == display(points, at: entry.date))
            }
            // At every whole minute of the 31, the latest entry at or before it shows what the rules give there.
            let firstMinute = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60 + 60)
            for step in 0..<31 {
                let date = firstMinute + minutes(Double(step))
                guard date <= now + minutes(31) else { break }
                let showing = plan.last { $0.date <= date }
                #expect(showing?.display == display(points, at: date))
            }
        }
    }
}
