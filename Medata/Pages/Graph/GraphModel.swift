import Dosing
import Foundation
import GRDB
import Observation
import Platform
import Records
import SwiftUI

/// What the Graph shows: the period, and the series built for it (records design, Graph). The
/// period is read and its series are built off the main actor, once per change of period, glucose
/// axis or data; the view reads the stored result only (11.14).
@MainActor
@Observable
final class GraphModel {
    private(set) var period: Period
    /// Whether the period showing holds the present moment; next and `Today` are disabled while
    /// it does (11.10).
    private(set) var isCurrent = true
    private(set) var series = GraphSeries.Output()
    /// The `cgm` line in data coordinates, x in seconds from the period's start and y in mmol/L:
    /// one element for each reading (11.2).
    private(set) var cgmPath = Path()
    /// The day's meals, intakes and doses, newest first; empty outside the Day range (11.12).
    private(set) var dayList: [Event] = []
    /// False until the first read has returned, so no empty state shows before it.
    private(set) var isLoaded = false
    /// How many times the series have been built.
    private(set) var builds = 0

    var options: GraphOptions {
        didSet {
            guard options != oldValue else { return }
            options.save(to: defaults)
            // The axis is the one option the series are built from (11.9).
            if options.axis != oldValue.axis {
                reloadSoon()
            }
        }
    }

    /// Glucose's target range; nil while the app has none to give.
    private(set) var target: ClosedRange<Double>?

    private var calendar: Calendar
    /// The read asked for last. An earlier one still running is not shown.
    private var generation = 0
    private var pending: Task<Void, Never>?

    private let database: any DatabaseReader
    private let eventLog: EventLog
    private let defaults: UserDefaults
    private let zone: () -> TimeZone
    private let now: () -> Date
    private let log = Log(category: "graph")

    init(
        database: any DatabaseReader, log: EventLog, target: ClosedRange<Double>? = nil, defaults: UserDefaults = .standard,
        zone: @escaping () -> TimeZone = { .current }, now: @escaping () -> Date = { .now }
    ) {
        let calendar = Calendar.medata(zone: zone())
        self.database = database
        eventLog = log
        self.target = target
        self.defaults = defaults
        self.zone = zone
        self.now = now
        self.calendar = calendar
        period = Period(.day, containing: now(), calendar: calendar)
        options = GraphOptions(defaults: defaults)
    }

    // MARK: Loading

    /// Reads the period, then reads it again at each change that can reach it, for as long as the
    /// task lives (1.4).
    func observe() async {
        // Subscribed before the first read, so no change between the two is missed.
        let changes = eventLog.changes()
        await reload()
        for await change in changes {
            await apply(change)
        }
    }

    /// Reloads when the change's span meets the period extended after it by the longest activity,
    /// since an activity is stored at its end, and before it by the longest a dose is on board; a
    /// nil span is everything.
    func apply(_ change: EventChange) async {
        if let span = change.span {
            let reach = period.interval.end + EventLog.longestActivity * 60
            let from = period.interval.start - EventLog.longestInsulin * 60
            guard span.upperBound >= from, span.lowerBound < reach else { return }
        }
        await reload()
    }

    /// Reads the period in one snapshot and builds its series, off the main actor. A read that
    /// throws leaves what is shown; the next change reads again (records design, Error Handling).
    func reload() async {
        generation += 1
        let asked = generation
        let start = ContinuousClock.now
        let (eventLog, period, axis, target) = (eventLog, period, options.axis, target)
        do {
            let built = try await database.read { db in
                let data = try eventLog.graphData(for: period, withDayList: period.range == .day, in: db)
                let series = GraphSeries.build(data, period: period, axis: axis, target: target) { Self.fall(of: $0, in: period.range) }
                return (series: series, path: Self.path(series.cgm, from: period.interval.start), dayList: data.dayList)
            }
            guard asked == generation else { return }
            series = built.series
            cgmPath = built.path
            dayList = built.dayList
            isLoaded = true
            builds += 1
            // The bound of a change of period or data (11.14).
            log.info("graph_loaded", .ms(since: start), .count(built.series.cgm.reduce(0) { $0 + $1.count }))
        } catch {
            let error = error as NSError
            log.error("graph_read_failed", .code("\(error.domain).\(error.code)"))
        }
    }

    /// The series carry the target range, so a new one builds them again (glucose 9.2).
    func setTarget(_ target: ClosedRange<Double>?) {
        guard target != self.target else { return }
        self.target = target
        reloadSoon()
    }

    /// Waits for the read a change of period, of axis or of target range asked for.
    func settled() async {
        await pending?.value
    }

    // MARK: Period (11.10)

    func stepPrevious() {
        show(period.previous)
    }

    func stepNext() {
        guard !isCurrent else { return }
        show(period.next)
    }

    /// Returns to the period holding the present moment.
    func showCurrent() {
        show(Period(period.range, containing: now(), calendar: calendar))
    }

    /// Keeps the period containing the start of the one showing, or the present moment where the
    /// current period shows.
    func setRange(_ range: Period.Range) {
        show(Period(range, containing: isCurrent ? now() : period.interval.start, calendar: calendar))
    }

    /// A new day or a new time zone: the period is taken again from the calendar as it now is,
    /// around the start of the one showing.
    func refresh() {
        calendar = .medata(zone: zone())
        show(Period(period.range, containing: period.interval.start, calendar: calendar))
    }

    /// `11 Jan 2027`, `11 – 17 Jan 2027`, `January 2027`.
    var title: String {
        let style = Date.FormatStyle(locale: Locale(identifier: "en_IE"), timeZone: calendar.timeZone)
        let (first, last) = (period.interval.start, period.interval.end - 1)
        let whole = style.day().month(.abbreviated).year()
        switch period.range {
        case .day:
            return first.formatted(whole)
        case .week:
            let sameYear = calendar.isDate(first, equalTo: last, toGranularity: .year)
            let sameMonth = calendar.isDate(first, equalTo: last, toGranularity: .month)
            let opening = sameMonth ? style.day() : sameYear ? style.day().month(.abbreviated) : whole
            return "\(first.formatted(opening)) – \(last.formatted(whole))"
        case .month:
            return first.formatted(style.month(.wide).year())
        }
    }

    // MARK: Private

    private func show(_ period: Period) {
        self.period = period
        isCurrent = period.isCurrent(at: now())
        reloadSoon()
    }

    private func reloadSoon() {
        pending = Task { await reload() }
    }

    /// How a dose is used up, by dosing's curves (11.5). A bolus has points as far apart as still
    /// looks smooth at the range's width; a basal dose falls in a straight line, so its ends do.
    private nonisolated static func fall(of kind: InsulinKind, in range: Period.Range) -> InsulinFall {
        switch kind {
        case .bolus:
            let step = switch range {
            case .day: 10.0
            case .week: 30.0
            case .month: 60.0
            }
            return InsulinFall(minutes: InsulinCurve.duration, step: step, remaining: InsulinCurve.fractionRemaining)
        case .basal:
            return InsulinFall(minutes: BasalFall.duration, step: BasalFall.duration, remaining: BasalFall.fractionRemaining)
        }
    }

    /// One move for each segment and one line for each reading after its first. A segment of one
    /// reading gets a line to itself, which a round line cap draws as a point (11.2).
    private nonisolated static func path(_ segments: [[GraphData.Point]], from start: Date) -> Path {
        var path = Path()
        for segment in segments {
            let points = segment.map { CGPoint(x: $0.time.timeIntervalSince(start), y: $0.value) }
            guard let first = points.first else { continue }
            path.move(to: first)
            if points.count == 1 {
                path.addLine(to: first)
            } else {
                points.dropFirst().forEach { path.addLine(to: $0) }
            }
        }
        return path
    }
}
