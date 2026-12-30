import Foundation
import GRDB
@testable import Medata
import Records
import SwiftUI
import Testing

/// The Graph's model (records 1.4, 11.8, 11.10, 11.14). Periods are UTC ones here; `start` is
/// 08:00 on Friday 15 January 2027 and the present moment is `start` unless a test moves it.
@MainActor
struct GraphModelTests {
    private let fixture: EntryFixture
    private let suite = "GraphModelTests-\(UUID())"
    private let defaults: UserDefaults
    private var start: Date { EntryFixture.start }
    private let day = 86_400.0
    private var midnight: Date { start - 8 * 3600 }

    init() throws {
        fixture = try EntryFixture()
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: Building (11.14)

    @Test func theSeriesAreBuiltOnceWhenThePeriodIsFirstRead() async throws {
        try insert(readings: (0..<100).map { start + Double($0) * 60 })
        try insert(.intake, at: start, value: 30)
        let model = model()
        #expect(model.builds == 0)
        #expect(!model.isLoaded)

        await model.reload()

        #expect(model.builds == 1)
        #expect(model.isLoaded)
        #expect(model.series.cgm.map(\.count) == [100])
        #expect(model.series.bars.map(\.grams) == [30])
        #expect(model.period.interval == DateInterval(start: midnight, duration: day))
    }

    @Test func theLineHoldsOneElementForEachReading() async throws {
        // Three stretches: 40 readings, one alone, and 9.
        try insert(readings: (0..<40).map { start + Double($0) * 60 } + [start + 2 * 3600] + (0..<9).map { start + 4 * 3600 + Double($0) * 60 })
        let model = model()
        await model.reload()

        var moves = 0
        var lines = 0
        model.cgmPath.forEach { element in
            switch element {
            case .move: moves += 1
            case .line: lines += 1
            default: Issue.record("the line holds only moves and lines")
            }
        }
        #expect(moves == 3)
        // A stretch of n readings is a move and n − 1 lines; a reading alone is a move and a
        // line to itself, which the round line cap draws as a point.
        #expect(lines == 39 + 1 + 8)
        // In data coordinates: seconds from the period's start, and mmol/L. A `Path` keeps single
        // precision, which is exact for whole seconds of a month and close for a value.
        let bounds = model.cgmPath.boundingRect
        #expect(bounds.minX == CGFloat(8 * 3600))
        #expect(bounds.width == CGFloat(4 * 3600 + 8 * 60))
        #expect(abs(bounds.minY - 6.2) < 0.0001)
        #expect(bounds.height == 0)
    }

    @Test func aChangeOfPeriodBuildsOnce() async throws {
        try insert(.intake, at: start - day, value: 20)
        let model = model()
        await model.reload()

        model.stepPrevious()
        await model.settled()
        #expect(model.builds == 2)
        #expect(model.series.bars.map(\.grams) == [20])

        model.setRange(.week)
        await model.settled()
        #expect(model.builds == 3)

        model.stepPrevious()
        await model.settled()
        model.showCurrent()
        await model.settled()
        #expect(model.builds == 5)

        // Next does nothing on the current period.
        model.stepNext()
        await model.settled()
        #expect(model.builds == 5)
    }

    @Test func aChangeOfTheGlucoseAxisBuildsOnceAndASeriesSwitchBuildsNothing() async throws {
        try insert(readings: [start], value: 14.2)
        let model = model()
        await model.reload()
        #expect(model.series.glucoseMaximum == 16)

        model.options.glucoseAxisMax = 12
        await model.settled()
        #expect(model.builds == 2)
        #expect(model.series.glucoseMaximum == 12)
        #expect(model.series.cgm.map { $0.map(\.value) } == [[12]], "plotted at the top edge (11.9)")

        // The switches change what is drawn, not what is built.
        model.options.carbs = false
        model.options.glucose = false
        model.options.insulin = false
        model.options.targetBand = false
        await model.settled()
        #expect(model.builds == 2)
    }

    // MARK: Changes (1.4)

    @Test func aChangeInsideThePeriodBuildsOnce() async throws {
        let model = model()
        await model.reload()

        await model.apply(try await change { try insert(.intake, at: start, value: 30) })

        #expect(model.builds == 2)
        #expect(model.series.bars.map(\.grams) == [30])
    }

    /// An activity is stored at its end and lasts 999 minutes at most, so one stored that long
    /// after the period can still reach into it; so can a dose of the 24 hours before it.
    @Test func aChangeWhoseSpanMissesTheExtendedPeriodReloadsNothing() async throws {
        let model = model()
        await model.reload()
        let end = midnight + day

        await model.apply(try await change { try insert(.intake, at: midnight - day - 1, value: 1) })
        await model.apply(try await change { try insert(.activity, at: end + 999 * 60, value: 999) })
        await model.apply(try await change { try insert(readings: [end + 2 * day]) })
        #expect(model.builds == 1)

        await model.apply(try await change { try insert(.activity, at: end + 999 * 60 - 1, value: 999) })
        #expect(model.builds == 2)
        #expect(model.series.activitySpans == [DateInterval(start: end - 1, end: end)])

        await model.apply(try await change { try insert(.intake, at: midnight, value: 1) })
        #expect(model.builds == 3)
    }

    @Test func aDoseStoredInThe24HoursBeforeThePeriodReloads() async throws {
        let model = model()
        await model.reload()

        await model.apply(try await change { try insert(.insulin, at: midnight - 12 * 3600, value: 20, kind: "basal") })

        #expect(model.builds == 2)
        #expect(model.series.insulin.isEmpty)
        #expect(model.series.insulinAreas.map { $0.points.map(\.units) } == [[10, 0]], "half is left after 12 hours")
    }

    /// Dosing's own curve, from the dose's units to nothing 360 minutes later (11.5).
    @Test func aBolusShadesFromItsUnitsToNothing() async throws {
        try insert(.insulin, at: start, value: 12, kind: "bolus")
        let model = model()
        await model.reload()

        let points = try #require(model.series.insulinAreas.first?.points)
        #expect(points.first?.time == start)
        #expect(points.first?.units == 12)
        #expect(points.last?.time == start + 360 * 60)
        #expect(points.last?.units == 0)
        let later = try #require(points.first { $0.time == start + 120 * 60 })
        #expect(abs(later.units - 12 * 0.450) < 0.02, "dosing 5.1's check value at two hours")
    }

    @Test func aChangeThatSpansThePeriodReloads() async throws {
        let model = model()
        await model.reload()
        let change = try await change {
            try fixture.storage.database.write { db in
                try fixture.log.insert([EventDraft(type: .intake, time: midnight - day, value: 1), EventDraft(type: .intake, time: midnight + 3 * day, value: 2)], in: db)
            }
        }
        await model.apply(change)
        #expect(model.builds == 2)
    }

    @Test func observingShowsARecordWrittenWhileThePeriodShows() async throws {
        let model = model()
        let observing = Task { await model.observe() }
        try await wait { model.isLoaded }

        try insert(.intake, at: start, value: 62)

        try await wait { model.series.bars.map(\.grams) == [62] }
        observing.cancel()
    }

    // MARK: Day list (11.12)

    @Test func theDayListIsReadOnlyInTheDayRange() async throws {
        try insert(.intake, at: start, value: 30)
        try insert(.insulin, at: start + 60, value: 12)
        try insert(.activity, at: start + 120, value: 45)
        let model = model()
        await model.reload()
        #expect(model.dayList.map(\.value) == [12, 30], "newest first, and no activity")

        model.setRange(.month)
        await model.settled()
        #expect(model.dayList.isEmpty)
    }

    // MARK: Stepping (11.10)

    @Test func theCurrentPeriodShowsFirstAndSteppingLeavesAndReturnsToIt() async throws {
        let model = model()
        #expect(model.isCurrent)
        #expect(model.title == "15 Jan 2027")

        model.stepPrevious()
        #expect(!model.isCurrent)
        #expect(model.title == "14 Jan 2027")
        model.stepPrevious()
        model.stepNext()
        model.stepNext()
        #expect(model.isCurrent)

        model.stepPrevious()
        model.showCurrent()
        #expect(model.isCurrent)
        #expect(model.period.interval.start == midnight)
        await model.settled()
    }

    @Test func nothingStepsPastTheCurrentPeriod() async throws {
        let model = model()
        model.stepNext()
        #expect(model.isCurrent)
        #expect(model.period.interval.start == midnight)
        await model.settled()
    }

    @Test func aChangeOfRangeKeepsThePresentMomentWhileTheCurrentPeriodShows() async throws {
        // The present moment is a Friday; its week began on Monday the 11th.
        let model = model()
        model.setRange(.week)
        #expect(model.period.interval == DateInterval(start: midnight - 4 * day, duration: 7 * day))
        #expect(model.isCurrent)
        #expect(model.title == "11 – 17 Jan 2027")

        model.setRange(.month)
        #expect(model.period.interval == DateInterval(start: midnight - 14 * day, duration: 31 * day))
        #expect(model.title == "January 2027")

        model.setRange(.day)
        #expect(model.period.interval.start == midnight, "today, not the first of the month")
        await model.settled()
    }

    @Test func aChangeOfRangeAwayFromTheCurrentPeriodKeepsTheEndOfTheOneShowing() async throws {
        let model = model()
        model.setRange(.month)
        model.stepPrevious()
        #expect(model.title == "December 2026")

        model.setRange(.day)
        #expect(model.title == "31 Dec 2026")
        // 31 December 2026 is a Thursday.
        model.setRange(.week)
        #expect(model.title == "28 Dec 2026 – 3 Jan 2027")
        #expect(!model.isCurrent)
        await model.settled()
    }

    @Test func aNewDayLeavesThePeriodShowingAndItIsNoLongerCurrent() async throws {
        let model = model()
        fixture.clock.now = start + day

        model.refresh()
        await model.settled()

        #expect(model.period.interval.start == midnight)
        #expect(!model.isCurrent)
    }

    // MARK: Hours (11.2, 11.15)

    @Test func hoursEndAtThePresentAndMoveWithItKeepingADraggedMark() async throws {
        fixture.clock.now = start + 33 * 60
        let model = model()
        model.setRange(.threeHours)
        #expect(model.isCurrent)
        #expect(model.title == "15 Jan 2027, 05:35 – 08:35")
        model.mark.time = start

        fixture.clock.now = start + 47 * 60
        await model.reload()

        #expect(model.title == "15 Jan 2027, 05:50 – 08:50")
        #expect(model.isCurrent)
        #expect(model.mark.time == start)
        await model.settled()
    }

    @Test func hoursStepByTheirLengthAndComeBackToThePresent() async throws {
        let model = model()
        model.setRange(.twelveHours)
        #expect(model.title == "14 – 15 Jan 2027, 20:05 – 08:05")
        model.mark.time = start
        model.stepPrevious()
        #expect(model.title == "14 Jan 2027, 08:05 – 20:05")
        #expect(!model.isCurrent)
        #expect(model.mark.time == nil)

        // An hour on, the next twelve hours no longer reach the present; the ones after would pass it.
        fixture.clock.now = start + 3600
        model.stepNext()
        #expect(model.title == "14 – 15 Jan 2027, 20:05 – 08:05")
        #expect(!model.isCurrent)
        await model.reload()
        #expect(model.title == "14 – 15 Jan 2027, 20:05 – 08:05", "an earlier window stays")
        model.stepNext()
        #expect(model.isCurrent)
        #expect(model.title == "14 – 15 Jan 2027, 21:05 – 09:05")
        await model.settled()
    }

    @Test func hoursFromAnEarlierPeriodEndWhereItEnds() async throws {
        let model = model()
        model.stepPrevious()
        model.setRange(.threeHours)
        #expect(model.title == "14 Jan 2027, 21:00 – 00:00")
        model.setRange(.sixHours)
        #expect(model.title == "14 Jan 2027, 18:00 – 00:00")
        model.setRange(.day)
        #expect(model.title == "14 Jan 2027")
        await model.settled()
    }

    @Test func hoursHaveTheReadingTheMarkWasDraggedToInTheirMiddle() async throws {
        let model = model()
        let marked = midnight + 4 * 3600
        model.mark.time = marked
        model.setRange(.threeHours)
        #expect(model.title == "15 Jan 2027, 02:35 – 05:35")
        #expect(model.mark.time == marked)
        #expect(!model.isCurrent)

        // As far as the present allows.
        model.mark.time = start - 600
        model.setRange(.sixHours)
        #expect(model.isCurrent)
        #expect(model.title == "15 Jan 2027, 02:05 – 08:05")
        #expect(model.mark.time == start - 600)
        await model.settled()
    }

    @Test func aDayHoldsTheReadingTheMarkWasDraggedTo() async throws {
        let model = model()
        model.setRange(.week)
        let marked = midnight - 2 * day + 3600
        model.mark.time = marked
        model.setRange(.day)
        #expect(model.title == "13 Jan 2027")
        #expect(model.mark.time == marked)
        await model.settled()
    }

    @Test func hoursOverTheNewYearNameBothYears() async throws {
        fixture.clock.now = midnight - 14 * day + 3 * 3600 + 420
        let model = model()
        model.setRange(.sixHours)
        #expect(model.title == "31 Dec 2026 – 1 Jan 2027, 21:10 – 03:10")
        await model.settled()
    }

    @Test func aNewDayLeavesHoursEndingAtThePresent() async throws {
        fixture.clock.now = midnight + 60
        let model = model()
        model.setRange(.threeHours)
        model.refresh()
        await model.settled()
        #expect(model.isCurrent)
        #expect(model.title == "14 – 15 Jan 2027, 21:05 – 00:05")

        model.stepPrevious()
        model.refresh()
        await model.settled()
        #expect(model.title == "14 Jan 2027, 18:05 – 21:05", "an earlier window stays")
    }

    @Test func hoursMoveOnWhenThePresentPassesTheirEndWithNoNewReading() async throws {
        let model = model()
        model.setRange(.threeHours)
        await model.settled()
        fixture.clock.now = start + 3600
        await model.followHours()
        #expect(model.title == "15 Jan 2027, 06:05 – 09:05")
    }

    // MARK: Options (11.8)

    @Test func everySeriesIsOnAndTheAxisIsAutomaticAtFirstUse() {
        let options = model().options
        #expect(options == GraphOptions())
        #expect(options.carbs && options.glucose && options.insulin && options.targetBand)
        #expect(options.axis == .automatic)
    }

    @Test func theOptionsAreKeptUnderTheirKeys() async throws {
        let model = model()
        model.options.carbs = false
        model.options.targetBand = false
        model.options.glucoseAxisMax = 18
        await model.settled()

        #expect(defaults.object(forKey: "graph.carbs") as? Bool == false)
        #expect(defaults.object(forKey: "graph.glucose") as? Bool == true)
        #expect(defaults.object(forKey: "graph.insulin") as? Bool == true)
        #expect(defaults.object(forKey: "graph.targetBand") as? Bool == false)
        #expect(defaults.integer(forKey: "graph.glucoseAxisMax") == 18)

        let relaunched = self.model()
        #expect(relaunched.options == model.options)
        #expect(relaunched.options.axis == .fixed(18))

        relaunched.options.glucoseAxisMax = nil
        await relaunched.settled()
        #expect(defaults.object(forKey: "graph.glucoseAxisMax") == nil, "absent for automatic")
    }

    @Test(arguments: [(7, 8), (8, 8), (25, 25), (26, 25)])
    func aStoredMaximumOutsideEightToTwentyFiveIsBroughtInside(stored: Int, used: Int) {
        defaults.set(stored, forKey: "graph.glucoseAxisMax")
        #expect(model().options.glucoseAxisMax == used)
    }

    @Test func theTargetRangeIsGivenToTheSeries() async throws {
        let none = model()
        await none.reload()
        #expect(none.series.target == nil)

        let model = model(target: 3.9...10)
        await model.reload()
        #expect(model.series.target == 3.9...10)
        #expect(model.series.glucoseMaximum == 10)
    }

    /// Glucose settings change the range while the Graph exists (glucose 9.2).
    @Test func aNewTargetRangeBuildsTheSeriesAgain() async throws {
        let model = model(target: 3.9...10)
        await model.reload()
        let builds = model.builds

        model.setTarget(4.5...9)
        await model.settled()
        #expect(model.series.target == 4.5...9)
        #expect(model.builds == builds + 1)

        // The range it already has builds nothing.
        model.setTarget(4.5...9)
        await model.settled()
        #expect(model.builds == builds + 1)
    }

    // MARK: Helpers

    private func model(target: ClosedRange<Double>? = nil) -> GraphModel {
        let clock = fixture.clock
        return GraphModel(
            database: fixture.storage.database, log: fixture.log, target: target, defaults: defaults, zone: { .gmt },
            now: { clock.now }
        )
    }

    private func insert(_ type: EventType, at time: Date, value: Double, kind: String? = nil) throws {
        try fixture.insert(EventDraft(type: type, time: time, value: value, kind: kind))
    }

    private func insert(readings times: [Date], value: Double = 6.2) throws {
        let drafts = times.map { ReadingDraft(time: $0, value: value, kind: "cgm", mark: "sensor") }
        _ = try fixture.storage.database.write { try fixture.log.insert(drafts, in: $0) }
    }

    /// The change the log announces for `write`.
    private func change(_ write: () throws -> Void) async throws -> EventChange {
        var changes = fixture.log.changes().makeAsyncIterator()
        try write()
        return try #require(await changes.next())
    }

    private func wait(for condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}
