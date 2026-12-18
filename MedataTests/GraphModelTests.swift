import Foundation
import GRDB
@testable import Medata
import MedataKit
import Platform
@testable import Records
import SwiftUI
import Testing

/// `GraphModel` against a database in a temporary directory, in `Europe/Dublin`, with its options in
/// a `UserDefaults` suite of its own and a present moment the tests set (records 1.4, 1.6, 11.8,
/// 11.10, 11.12, 11.14).
@MainActor
final class GraphModelTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "GraphModelTests-\(UUID())")
    private let suite = "GraphModelTests-\(UUID())"
    private let storage: Storage
    private let log: EventLog
    private let defaults: UserDefaults
    private let dublin: TimeZone
    private let calendar: Calendar
    /// The present moment the model reads: Wednesday 14 January 2026, 12:00 in Dublin, unless a test moves it.
    private var now: Date

    init() throws {
        let dublin = try #require(TimeZone(identifier: "Europe/Dublin"))
        storage = try Storage(directory: directory, schema: Schema.all)
        log = EventLog(storage: storage, zone: { dublin })
        defaults = try #require(UserDefaults(suiteName: suite))
        calendar = .medata(zone: dublin)
        self.dublin = dublin
        now = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 14, hour: 12)))
    }

    deinit {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Helpers

    private func model() -> GraphModel {
        let dublin = dublin
        return GraphModel(log: log, defaults: defaults, now: { self.now }, zone: { dublin })
    }

    @discardableResult
    private func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    /// Local time in Dublin, in January 2026 unless another month is given.
    private func at(day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 1, year: Int = 2026) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    private func period(_ range: Period.Range, containing date: Date) -> Period {
        Period(range, containing: date, calendar: calendar)
    }

    private func intake(at time: Date) throws {
        try write { try log.insert(EventDraft(type: .intake, time: time, value: 30, mark: "manual"), in: $0) }
    }

    private func cgm(at minutes: [Double], from start: Date) throws {
        try write { db in
            try log.insert(minutes.map { ReadingDraft(time: start + $0 * 60, value: 6.2, kind: "cgm", mark: "libre") }, in: db)
        }
    }

    /// The elements of a path: one move and one line per further reading for each segment.
    private func elements(_ path: Path) -> Int {
        var count = 0
        path.forEach { _ in count += 1 }
        return count
    }

    // MARK: Building (11.14)

    @Test func theSeriesAreBuiltOncePerChangeOfPeriodAxisOrData() async throws {
        let model = model()
        await model.load()
        #expect(model.builds == 1)
        #expect(model.shown?.period == model.period)

        await model.showPrevious()
        #expect(model.builds == 2)
        await model.setRange(.week)
        #expect(model.builds == 3)
        await model.setAxisMaximum(12).value
        #expect(model.builds == 4)
        #expect(model.shown?.series.glucoseMaximum == 12)

        model.showsCarbs = false
        model.showsGlucose = false
        model.showsInsulin = false
        model.showsTarget = false
        #expect(model.builds == 4, "a series switched off is not drawn; nothing is built again")

        let changes = log.changes()
        var received = changes.makeAsyncIterator()
        try intake(at: try at(day: 13, 9))                            // in the week of 12 January
        await model.apply(try #require(await received.next()))
        #expect(model.builds == 5)
        #expect(model.shown?.series.bars.count == 1)
    }

    /// A change reloads the Graph only when its span meets the period, extended by 999 minutes for an
    /// activity that began inside the period and ends after it, or covers everything (1.4).
    @Test func aChangeWhoseSpanMissesThePeriodExtendedBy999MinutesReloadsNothing() async throws {
        let model = model()                                           // 14 January
        await model.load()
        let extendedEnd = try at(day: 15, 0) + 999 * 60               // 15 January, 16:39
        let cases: [(ClosedRange<Date>?, Bool)] = [
            (try at(day: 13, 10) ... at(day: 14, 0) - 0.001, false),
            (try at(day: 13, 10) ... at(day: 14, 0), true),
            (try at(day: 14, 9) ... at(day: 14, 9), true),
            (extendedEnd - 0.001 ... extendedEnd, true),
            (extendedEnd ... extendedEnd + 3600, false),
            (try at(day: 20, 9) ... at(day: 20, 9), false),
            (try at(day: 1, 0) ... at(day: 31, 0), true),
            (nil, true),
        ]
        for (span, reloads) in cases {
            let before = model.builds
            await model.apply(EventChange(streams: [.activity], span: span))
            #expect(model.builds == before + (reloads ? 1 : 0), "\(String(describing: span))")
        }
    }

    // MARK: Stepping (11.10)

    @Test func stepsToThePreviousAndNextPeriodAndBackToTheCurrentOne() async throws {
        let model = model()
        await model.load()
        #expect(model.period == period(.day, containing: now))
        #expect(model.isCurrent)

        await model.showPrevious()
        await model.showPrevious()
        #expect(try model.period == period(.day, containing: at(day: 12, 0)))
        #expect(!model.isCurrent)
        #expect(model.shown?.period == model.period)

        await model.showNext()
        #expect(try model.period == period(.day, containing: at(day: 13, 0)))
        await model.showToday()
        #expect(model.period == period(.day, containing: now))
        #expect(model.isCurrent)
    }

    /// The new range keeps the period holding the start of the one showing, or the present moment
    /// where the current period shows.
    @Test func changingTheRangeKeepsThePeriodShowingOrThePresent() async throws {
        let model = model()
        await model.load()
        await model.setRange(.month)
        #expect(model.period == period(.month, containing: now))

        await model.showPrevious()                                    // December 2025
        await model.setRange(.week)
        #expect(try model.period == period(.week, containing: at(day: 1, 0, month: 12, year: 2025)))
        #expect(try model.period.interval.start == at(day: 1, 0, month: 12, year: 2025), "1 December 2025 is a Monday")
        await model.setRange(.day)
        #expect(try model.period == period(.day, containing: at(day: 1, 0, month: 12, year: 2025)))

        await model.showToday()
        await model.setRange(.week)
        #expect(model.period == period(.week, containing: now))
        await model.setRange(.day)
        #expect(model.period == period(.day, containing: now), "the current week gives today, not its Monday")
    }

    /// At midnight the current period moves on to the new current one; an earlier period stays (1.6).
    @Test func aNewDayMovesTheCurrentPeriodOnAndLeavesAnEarlierOneWhereItIs() async throws {
        now = try at(day: 14, 23, 59)
        let current = model()
        await current.load()
        let earlier = model()
        await earlier.showPrevious()

        now = try at(day: 15, 0, 1)
        await current.recalendar()
        await earlier.recalendar()
        #expect(try current.period == period(.day, containing: at(day: 15, 0)))
        #expect(current.isCurrent)
        #expect(try earlier.period == period(.day, containing: at(day: 13, 0)))
    }

    // MARK: Options (11.8)

    @Test func theOptionsAreAllOnAndAutomaticAtFirstUseAndKeptUnderTheirKeys() async throws {
        let first = model()
        #expect(first.showsCarbs && first.showsGlucose && first.showsInsulin && first.showsTarget)
        #expect(first.axisMaximum == nil)

        first.showsCarbs = false
        first.showsInsulin = false
        first.showsTarget = false
        await first.setAxisMaximum(14).value
        #expect(defaults.object(forKey: "graph.carbs") as? Bool == false)
        #expect(defaults.object(forKey: "graph.glucose") as? Bool ?? true)
        #expect(defaults.object(forKey: "graph.insulin") as? Bool == false)
        #expect(defaults.object(forKey: "graph.targetBand") as? Bool == false)
        #expect(defaults.object(forKey: "graph.glucoseAxisMax") as? Int == 14)

        let second = model()
        #expect(!second.showsCarbs && second.showsGlucose && !second.showsInsulin && !second.showsTarget)
        #expect(second.axisMaximum == 14)

        await second.setAxisMaximum(nil).value
        #expect(defaults.object(forKey: "graph.glucoseAxisMax") == nil, "automatic is the key's absence")
        #expect(model().axisMaximum == nil)
    }

    // MARK: What is shown (11.2, 11.12)

    @Test func theDayListIsReadInTheDayRangeOnly() async throws {
        try intake(at: try at(day: 14, 8))
        let model = model()
        await model.load()
        #expect(model.shown?.dayList.count == 1)
        await model.setRange(.week)
        #expect(model.shown?.dayList.isEmpty == true)
    }

    /// The `cgm` line is one path with an element per reading of each joined segment; a reading with
    /// a gap on both sides is a point of its own (11.2).
    @Test func theCgmLineIsOnePathWithAnElementPerJoinedReading() async throws {
        try cgm(at: [0, 1, 2, 3, 40, 80, 81], from: try at(day: 14, 6))
        let model = model()
        await model.load()
        let shown = try #require(model.shown)
        #expect(elements(shown.cgmPath) == 6)
        #expect(try shown.cgmPoints == [GraphPoint(time: at(day: 14, 6, 40), value: 6.2)])
        #expect(try shown.cgmPath.boundingRect.minX == at(day: 14, 6).timeIntervalSince(model.period.interval.start), "x is seconds from the period's start")
        // A path holds its coordinates as `Float`.
        #expect(abs(shown.cgmPath.boundingRect.minY - 6.2) < 0.0001, "y is mmol/L")
    }
}
