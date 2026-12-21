import Foundation
import GRDB
import Observation
import LibreLinkUp
import Platform
import Records
import Synchronization
import WidgetShared

/// The current glucose for any instant, and the snapshot the widgets read (glucose design,
/// Glucose service). It follows the database, so a reading stored, changed or deleted by any route
/// reaches Home, the snapshot and the widgets by one path (7.5, 10.2, 11.2).
@MainActor
@Observable
public final class GlucoseService {
    /// What current glucose and the trend need now: the readings of the last 3 hours, and the
    /// latest `cgm` and the latest `bgl` reading of any age. Oldest first.
    public private(set) var recent: [GlucosePoint] = []
    /// How many stored readings are marked disputed (2.3).
    public private(set) var disputedCount = 0
    /// A change is stored and published at once; it touches no record (8.2, 9.2).
    public var settings: GlucoseSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            holdWindow.withLock { $0 = Self.holdWindow(settings) }
            publish()
        }
    }

    private var cgmDeliveredThrough: Date?
    private let eventLog: EventLog
    /// The hold window as `settings` has it, for `current(at:in:)`, which runs off the main actor.
    private nonisolated let holdWindow: Mutex<TimeInterval>
    private let defaults: UserDefaults
    private let container: URL
    private let reloadWidgets: @Sendable () -> Void
    private let log: Log
    @ObservationIgnored private var observing: Task<Void, Never>?

    /// `container` is where the snapshot is written (`SharedContainer.glucose`); `reloadWidgets`
    /// asks the system to refresh the widgets. Both happen at once, and again at every change of
    /// the readings or the settings.
    public init(
        storage: Storage, eventLog: EventLog, defaults: UserDefaults, container: URL, log: Log = Log(category: "glucose"),
        reloadWidgets: @escaping @Sendable () -> Void
    ) {
        self.eventLog = eventLog
        self.log = log
        self.defaults = defaults
        self.container = container
        self.reloadWidgets = reloadWidgets
        let settings = GlucoseSettings(defaults: defaults)
        self.settings = settings
        holdWindow = Mutex(Self.holdWindow(settings))
        // Read here so the first snapshot holds the readings; a read that throws leaves it to the observation.
        if let observed = try? storage.database.read({ try Observed(eventLog: eventLog, in: $0) }) {
            take(observed)
        }
        publish()

        let observation = ValueObservation.tracking { try Observed(eventLog: eventLog, in: $0) }.removeDuplicates()
        let (database, log) = (storage.database, log)
        observing = Task { [weak self] in
            do {
                for try await observed in observation.values(in: database) {
                    self?.apply(observed)
                }
            } catch {
                let error = error as NSError
                log.error("observation_failed", .code("\(error.domain).\(error.code)"))
            }
        }
    }

    isolated deinit {
        observing?.cancel()
    }

    /// The current glucose and trend at `instant`, from `recent`: for now, and for each minute a
    /// surface redraws (8.1, 8.5).
    public func current(at instant: Date) -> CurrentGlucose? {
        GlucoseRules.currentGlucose(recent, holdWindow: Self.holdWindow(settings), at: instant)
    }

    /// The current glucose and trend at any instant, now or past, read from the database: the
    /// readings of the 30 minutes before it and the latest reading at or before it, through the
    /// same rules (8.1, 8.3). Dosing's glucose is read here; no other code selects a current reading.
    public nonisolated func current(at instant: Date, in db: Database) throws -> CurrentGlucose? {
        // The log's reads end before their bound, so the bound is the millisecond after the instant.
        let after = Date(storedMilliseconds: GlucoseRules.milliseconds(of: instant) + 1)
        var readings = try eventLog.readings(kind: nil, from: instant - GlucoseRules.trendWindow, to: after, in: db)
        if readings.isEmpty, let latest = try eventLog.latestReading(kind: nil, before: after, in: db) {
            readings = [latest]
        }
        let points = readings.compactMap(GlucosePoint.init)
        return GlucoseRules.currentGlucose(points, holdWindow: holdWindow.withLock { $0 }, at: instant)
    }

    // MARK: Private

    private nonisolated static func holdWindow(_ settings: GlucoseSettings) -> TimeInterval {
        TimeInterval(settings.holdWindowMinutes * 60)
    }

    private func apply(_ observed: Observed) {
        guard observed.points != recent || observed.disputedCount != disputedCount || observed.cgmDeliveredThrough != cgmDeliveredThrough else {
            return
        }
        take(observed)
        publish()
    }

    private func take(_ observed: Observed) {
        recent = observed.points
        disputedCount = observed.disputedCount
        cgmDeliveredThrough = observed.cgmDeliveredThrough
    }

    /// Writes the snapshot, then asks for the widgets to be refreshed. A write that fails is
    /// logged; the snapshot before it stands until the next change.
    private func publish() {
        let snapshot = GlucoseSnapshot(
            points: recent, holdWindowMinutes: settings.holdWindowMinutes, target: settings.target,
            libreLinkUpSelected: settings.cgmConnection == .libreLinkUp, cgmDeliveredThrough: cgmDeliveredThrough
        )
        let start = ContinuousClock.now
        do {
            try snapshot.write(to: container)
            reloadWidgets()
            log.info(GlucoseLog.snapshotWritten(points: recent.count, duration: ContinuousClock.now - start))
        } catch {
            let error = error as NSError
            log.error("snapshot_write_failed", .code("\(error.domain).\(error.code)"))
        }
    }
}

/// What the service follows in the database.
private struct Observed: Equatable, Sendable {
    static let span: TimeInterval = 3 * 60 * 60

    let points: [GlucosePoint]
    let disputedCount: Int
    let cgmDeliveredThrough: Date?

    init(eventLog: EventLog, in db: Database) throws {
        let since = Date.now - Self.span
        // No upper bound: a reading timed ahead of the clock becomes current when its time comes.
        var readings = try eventLog.readings(kind: nil, from: since, to: .distantFuture, in: db)
        for provenance in [Provenance.cgm, .bgl] where !readings.contains(where: { $0.kind == provenance.rawValue }) {
            if let latest = try eventLog.latestReading(kind: provenance.rawValue, before: since, in: db) {
                readings.append(latest)
            }
        }
        points = readings.sorted { ($0.time, $0.seq) < ($1.time, $1.seq) }.compactMap(GlucosePoint.init)
        disputedCount = try GlucoseState.disputedCount(db)
        cgmDeliveredThrough = try GlucoseState.read(db).cgmDeliveredThrough.map(Date.init(storedMilliseconds:))
    }
}

extension GlucosePoint {
    /// A stored reading as a point; nil for a kind this build does not know.
    init?(_ reading: Reading) {
        guard let provenance = Provenance(rawValue: reading.kind) else { return nil }
        self.init(time: reading.time, mmol: reading.value, provenance: provenance, seq: reading.seq)
    }
}

extension Date {
    /// The `Date` of a time stored as whole milliseconds since 1970.
    init(storedMilliseconds: Int64) {
        self.init(timeIntervalSince1970: Double(storedMilliseconds) / 1000)
    }
}
