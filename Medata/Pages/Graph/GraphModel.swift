import Foundation
import GRDB
import Observation
import Platform
import Records
import SwiftUI

/// What the Graph shows: the period, its series built once per change of period, axis or data,
/// the Day list, and the options kept between launches (records design, Graph). Reads and builds run
/// on a pool reader, off the main actor; the view reads stored values only (11.14).
@MainActor @Observable
final class GraphModel {
    static let carbsKey = "graph.carbs"
    static let glucoseKey = "graph.glucose"
    static let insulinKey = "graph.insulin"
    static let targetBandKey = "graph.targetBand"
    /// Absent for the automatic axis (11.8).
    static let axisKey = "graph.glucoseAxisMax"
    /// The fixed maximums the options offer, in mmol/L (11.8).
    static let axisMaximums = 8 ... 25
    /// How long after the period an activity that began inside it can end (11.6).
    static let activityReach: TimeInterval = 999 * 60

    /// One period's series, ready to draw. Kept as one value so the chart never draws one period's
    /// line against another period's axis while a load runs.
    nonisolated struct Shown: Sendable {
        let period: Period
        let series: GraphSeries.Output
        let dayList: [Event]
        /// The `cgm` segments of two or more readings as one path in data coordinates, x in seconds
        /// from the period's start and y in mmol/L: one element per reading (11.2).
        let cgmPath: Path
        /// The `cgm` readings with a gap on both sides, each drawn as a point (11.2).
        let cgmPoints: [GraphPoint]
    }

    private(set) var period: Period
    private(set) var shown: Shown?
    /// Nil for the automatic axis.
    private(set) var axisMaximum: Int?
    var showsCarbs: Bool { didSet { defaults.set(showsCarbs, forKey: Self.carbsKey) } }
    var showsGlucose: Bool { didSet { defaults.set(showsGlucose, forKey: Self.glucoseKey) } }
    var showsInsulin: Bool { didSet { defaults.set(showsInsulin, forKey: Self.insulinKey) } }
    var showsTarget: Bool { didSet { defaults.set(showsTarget, forKey: Self.targetBandKey) } }
    /// Glucose's target range; nil until glucose supplies one (11.7).
    let target: ClosedRange<Double>?
    /// The calendar of the device's zone, rebuilt at a change of zone (1.6).
    @ObservationIgnored private(set) var calendar: Calendar
    /// The number of series built and shown, for the tests of 11.14.
    @ObservationIgnored private(set) var builds = 0
    /// True when the period showing was the current one as it was chosen, so a new day moves it on.
    @ObservationIgnored private var followsNow = true
    /// Counts loads, so a load that a later one overtook is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var following: Task<Void, Never>?
    private let log: EventLog
    private let defaults: UserDefaults
    private let now: () -> Date
    private let zone: () -> TimeZone
    private let logger = Log(category: "graph")

    init(
        log: EventLog, target: ClosedRange<Double>? = nil, defaults: UserDefaults = .standard, now: @escaping () -> Date = { .now },
        zone: @escaping () -> TimeZone = { .current }
    ) {
        let calendar = Calendar.medata(zone: zone())
        self.log = log
        self.target = target
        self.defaults = defaults
        self.now = now
        self.zone = zone
        self.calendar = calendar
        period = Period(.day, containing: now(), calendar: calendar)
        showsCarbs = defaults.object(forKey: Self.carbsKey) as? Bool ?? true
        showsGlucose = defaults.object(forKey: Self.glucoseKey) as? Bool ?? true
        showsInsulin = defaults.object(forKey: Self.insulinKey) as? Bool ?? true
        showsTarget = defaults.object(forKey: Self.targetBandKey) as? Bool ?? true
        axisMaximum = defaults.object(forKey: Self.axisKey) as? Int
    }

    /// True while the current period shows; next and `Today` are then disabled (11.10).
    var isCurrent: Bool {
        period.isCurrent(at: now())
    }

    /// Loads the period, then follows every write to the event log for as long as the model exists,
    /// whether or not the page is showing (1.4).
    func start() {
        guard following == nil else { return }
        let changes = log.changes()
        following = Task { [weak self] in
            await self?.load()
            for await change in changes {
                guard let self else { return }
                await apply(change)
            }
        }
    }

    /// Reads the period and builds its series. Logs how long it took and how many `cgm` readings
    /// it plots, for the check on the phone.
    func load() async {
        generation += 1
        let current = generation
        let loader = GraphLoader(log: log, period: period, axis: axis, target: target)
        let start = ContinuousClock.now
        do {
            let shown = try await log.storage.database.read { db in try loader.load(in: db) }
            guard current == generation else { return }
            self.shown = shown
            builds += 1
            logger.info("graph_loaded", .ms(since: start), .count(shown.series.cgm.reduce(0) { $0 + $1.count }))
        } catch {
            // The chart keeps what it shows and reads again at the next change (design, Error Handling).
            logger.error("graph_read_failed")
        }
    }

    /// Reloads when the change's span meets the period, extended by 999 minutes for an activity that
    /// began inside it and ends after it, or when the change covers everything (1.4).
    func apply(_ change: EventChange) async {
        if let span = change.span {
            guard span.lowerBound < period.interval.end + Self.activityReach, span.upperBound >= period.interval.start else { return }
        }
        await load()
    }

    func showPrevious() async {
        await show(period.previous)
    }

    func showNext() async {
        await show(period.next)
    }

    func showToday() async {
        await show(Period(period.range, containing: now(), calendar: calendar))
    }

    /// The new range keeps the period holding the start of the one showing, or the present moment
    /// where the current period shows (records design, Graph: Stepping).
    func setRange(_ range: Period.Range) async {
        guard range != period.range else { return }
        let anchor = followsNow ? now() : period.interval.start
        await show(Period(range, containing: anchor, calendar: calendar))
    }

    /// Sets the glucose axis's maximum, or nil for automatic, and keeps it. The choice changes at
    /// once, for the control showing it; the returned task builds the series again (11.8).
    @discardableResult
    func setAxisMaximum(_ maximum: Int?) -> Task<Void, Never> {
        axisMaximum = maximum
        if let maximum {
            defaults.set(maximum, forKey: Self.axisKey)
        } else {
            defaults.removeObject(forKey: Self.axisKey)
        }
        return Task { await load() }
    }

    /// Switches to a fixed axis starting at the automatic maximum showing, within 8 to 25, so the
    /// chart does not jump; or back to automatic.
    @discardableResult
    func setFixedAxis(_ fixed: Bool) -> Task<Void, Never> {
        guard fixed else { return setAxisMaximum(nil) }
        let automatic = shown.map { Int($0.series.glucoseMaximum) } ?? Self.axisMaximums.lowerBound
        return setAxisMaximum(min(max(automatic, Self.axisMaximums.lowerBound), Self.axisMaximums.upperBound))
    }

    /// After a new day or a change of time zone: the calendar of the zone now, and the current
    /// period where the current one showed (1.6).
    func recalendar() async {
        calendar = .medata(zone: zone())
        // The middle of the period showing, so a zone a few hours away keeps the same day.
        let anchor = followsNow ? now() : period.interval.start + period.interval.duration / 2
        await show(Period(period.range, containing: anchor, calendar: calendar))
    }

    // MARK: Internals

    private var axis: GlucoseAxis {
        axisMaximum.map { .fixed(Double($0)) } ?? .automatic
    }

    private func show(_ newPeriod: Period) async {
        period = newPeriod
        followsNow = newPeriod.isCurrent(at: now())
        await load()
    }
}

/// Reads one period and builds what the chart draws. Nonisolated, as it runs on a pool reader.
private nonisolated struct GraphLoader: Sendable {
    let log: EventLog
    let period: Period
    let axis: GlucoseAxis
    let target: ClosedRange<Double>?

    func load(in db: Database) throws -> GraphModel.Shown {
        let data = try log.graphData(for: period, withDayList: period.range == .day, in: db)
        let series = GraphSeries.build(data, period: period, axis: axis, target: target)
        var path = Path()
        var points: [GraphPoint] = []
        for segment in series.cgm {
            guard segment.count > 1 else {
                points += segment
                continue
            }
            path.move(to: position(segment[0]))
            for reading in segment.dropFirst() {
                path.addLine(to: position(reading))
            }
        }
        return GraphModel.Shown(period: period, series: series, dayList: data.dayList, cgmPath: path, cgmPoints: points)
    }

    private func position(_ reading: GraphPoint) -> CGPoint {
        CGPoint(x: reading.time.timeIntervalSince(period.interval.start), y: reading.value)
    }
}
