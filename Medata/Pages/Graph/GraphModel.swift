import Dosing
import Foundation
import GRDB
import Observation
import Platform
import Records
import SwiftUI

/// The reading the mark was dragged to. Observed apart from the model, so a drag redraws the mark alone.
@MainActor
@Observable
final class GraphMark {
    /// The time of the reading under the mark; nil while it sits on the latest.
    var time: Date?
}

/// What the Graph shows: the period, and the series built for it (records design, Graph). The
/// period is read and its series are built off the main actor, once per change of period, glucose
/// axis or data; the view reads the stored result only (11.14).
@MainActor
@Observable
final class GraphModel {
    private(set) var period: Period
    /// Whether the period showing holds the present moment; next and `Now` are disabled while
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

    /// The marked reading (11.2). A step or a choice of range puts it back on the latest.
    let mark = GraphMark()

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
        // The current period of hours ends at the present, so it moves with it (11.15).
        if isCurrent, period.range.hours != nil {
            period = Period(period.range, containing: now(), calendar: calendar)
        }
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
        let next = period.next
        // Hours that would reach past the present are the current ones.
        if next.range.hours != nil, next.interval.end > now() {
            showCurrent()
        } else {
            show(next)
        }
    }

    /// Reads again once the present passes the end of the current hours, which moves them on where
    /// no reading arrives to do it (11.15). The page runs it anew for each period.
    func followHours() async {
        guard isCurrent, period.range.hours != nil else { return }
        do {
            try await Task.sleep(for: .seconds(max(period.interval.end.timeIntervalSince(now()), 0) + 1))
        } catch {
            return
        }
        await reload()
    }

    /// Returns to the period holding the present moment.
    func showCurrent() {
        show(Period(period.range, containing: now(), calendar: calendar))
    }

    /// The new range holds the reading the mark was dragged to, hours having it in their middle, and
    /// keeps it marked. With none dragged it is the current period where that shows, and else holds
    /// the end of the one showing (11.15).
    func setRange(_ range: Period.Range) {
        let now = now()
        let marked = mark.time
        // The end belongs to the next period, hence the second before it.
        var moment = marked ?? (isCurrent ? now : period.interval.end - 1)
        if let marked, let hours = range.hours {
            moment = min(marked + Double(hours) * 1800, now)
        }
        show(Period(range, containing: moment, calendar: calendar))
        mark.time = marked
    }

    /// A new day or a new time zone: the period is taken again from the calendar as it now is,
    /// around the start of the one showing.
    func refresh() {
        calendar = .medata(zone: zone())
        guard period.range.hours != nil else {
            show(Period(period.range, containing: period.interval.start, calendar: calendar))
            return
        }
        // The same hours, told in the new zone; the read moves the current ones to the present.
        period = Period(period.range, containing: period.interval.end - 1, calendar: calendar)
        reloadSoon()
    }

    /// Whether times of the clock alone place a reading in the period: hours and a day.
    var isWithinADay: Bool { period.range != .week && period.range != .month }

    /// `11 Jan 2027`, `11 – 17 Jan 2027`, `January 2027`; for hours `11 Jan 2027, 15:35 – 18:35`.
    var title: String {
        let style = Date.FormatStyle(locale: Locale(identifier: "en_IE"), timeZone: calendar.timeZone)
        let (first, last) = (period.interval.start, period.interval.end - 1)
        let whole = style.day().month(.abbreviated).year()
        // `11 Jan 2027`, or `11 – 12 Jan 2027` for two days.
        var dates: String {
            guard !calendar.isDate(first, inSameDayAs: last) else { return first.formatted(whole) }
            let sameYear = calendar.isDate(first, equalTo: last, toGranularity: .year)
            let sameMonth = calendar.isDate(first, equalTo: last, toGranularity: .month)
            let opening = sameMonth ? style.day() : sameYear ? style.day().month(.abbreviated) : whole
            return "\(first.formatted(opening)) – \(last.formatted(whole))"
        }
        switch period.range {
        case .day, .week:
            return dates
        case .month:
            return first.formatted(style.month(.wide).year())
        case .threeHours, .sixHours, .twelveHours:
            let time = style.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
            return "\(dates), \(first.formatted(time)) – \(period.interval.end.formatted(time))"
        }
    }

    // MARK: Private

    private func show(_ period: Period) {
        if period != self.period {
            mark.time = nil
        }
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
            case .week: 30.0
            case .month: 60.0
            default: 10.0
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
