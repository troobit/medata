import Foundation
import GRDB
import Observation
import Platform
import Records
import Synchronization
import WidgetShared

/// Current glucose for any instant, and the snapshot the widgets read (glucose design, Glucose
/// service). One `ValueObservation` follows the readings, so a reading stored, edited or deleted by
/// any route reaches Home, the snapshot and the widgets by one path (7.5, 10.2, 11.2).
@MainActor @Observable public final class GlucoseService {
    /// What current glucose and trend need now, and the widgets' chart: the readings of the last
    /// 3 hours, and the latest `cgm` and the latest `bgl` reading of any age, oldest first.
    public private(set) var recent: [GlucosePoint] = []
    /// Stored readings marked disputed (2.3).
    public private(set) var disputedCount = 0
    /// Kept in `UserDefaults`; a change republishes the snapshot and touches no record (9.2).
    public var settings: GlucoseSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            holdWindow.withLock { $0 = settings.holdWindow }
            publish()
        }
    }

    @ObservationIgnored private var deliveredThrough: Date?
    @ObservationIgnored private var observation: AnyDatabaseCancellable?
    private nonisolated let eventLog: EventLog
    /// The hold window for `current(at:in:)`, which runs off the main actor.
    private nonisolated let holdWindow: Mutex<TimeInterval>
    private let defaults: UserDefaults
    private let container: URL
    private let reloadWidgets: @Sendable () -> Void
    private let log: Log

    /// `container` is `SharedContainer.glucose`. The snapshot is written before this returns, so
    /// it is published on a background launch with no scene.
    public init(
        storage: Storage, eventLog: EventLog, defaults: UserDefaults, container: URL, log: Log = Log(category: "glucose"),
        reloadWidgets: @escaping @Sendable () -> Void
    ) {
        self.log = log
        let settings = GlucoseSettings.load(from: defaults)
        self.settings = settings
        self.eventLog = eventLog
        holdWindow = Mutex(settings.holdWindow)
        self.defaults = defaults
        self.container = container
        self.reloadWidgets = reloadWidgets
        observation = ValueObservation
            .tracking { db in try Observed(db, eventLog: eventLog, now: .now) }
            .removeDuplicates()
            .start(in: storage.database, scheduling: .immediate) { [weak self] error in
                let error = error as NSError
                self?.log.error("observation_failed", .code("\(error.domain).\(error.code)"))
            } onChange: { [weak self] observed in
                self?.apply(observed)
            }
    }

    // MARK: Current glucose (8.1, 8.3)

    /// The current glucose and trend at `instant`, from `recent`: right for now and the minutes
    /// before it, as Home asks each minute.
    public func current(at instant: Date) -> CurrentGlucose? {
        GlucoseRules.currentGlucose(recent, holdWindow: settings.holdWindow, at: instant)
    }

    /// The current glucose and trend at any instant, read from the database: the readings of the
    /// 30 minutes before it and the latest at or before it. What dosing takes; no other code
    /// selects a current reading.
    public nonisolated func current(at instant: Date, in db: Database) throws -> CurrentGlucose? {
        let end = Date(milliseconds: instant.milliseconds + 1)
        var readings = try eventLog.readings(kind: nil, from: Date(milliseconds: instant.milliseconds - 30 * 60_000), to: end, in: db)
        if let latest = try eventLog.latestReading(kind: nil, before: end, in: db), !readings.contains(where: { $0.seq == latest.seq }) {
            readings.insert(latest, at: 0)
        }
        return GlucoseRules.currentGlucose(readings.compactMap(GlucosePoint.init), holdWindow: holdWindow.withLock { $0 }, at: instant)
    }

    // MARK: Publishing (11.2)

    private func apply(_ observed: Observed) {
        recent = observed.points
        disputedCount = observed.disputedCount
        deliveredThrough = observed.deliveredThrough
        publish()
    }

    /// Writes the snapshot, then asks for the widgets to reload, and logs how long the two took. A
    /// failed write leaves the previous snapshot, which the next change replaces.
    private func publish() {
        let start = ContinuousClock.now
        let snapshot = GlucoseSnapshot(
            points: recent, holdWindowMinutes: settings.holdWindowMinutes, target: settings.target,
            libreLinkUpSelected: settings.cgmConnection == .libreLinkUp, cgmDeliveredThrough: deliveredThrough
        )
        do {
            try snapshot.write(to: container)
        } catch {
            let error = error as NSError
            log.error("snapshot_write_failed", .code("\(error.domain).\(error.code)"))
            return
        }
        reloadWidgets()
        log.info("snapshot_published", .ms(since: start))
    }
}

/// What the service follows, read in one snapshot of the database.
private struct Observed: Equatable, Sendable {
    let points: [GlucosePoint]
    let disputedCount: Int
    let deliveredThrough: Date?

    init(_ db: Database, eventLog: EventLog, now: Date) throws {
        var readings = try eventLog.readings(kind: nil, from: now.addingTimeInterval(-3 * 3600), to: .distantFuture, in: db)
        for provenance in [Provenance.cgm, .bgl] {
            let latest = try eventLog.latestReading(kind: provenance.rawValue, before: .distantFuture, in: db)
            if let latest, !readings.contains(where: { $0.seq == latest.seq }) {
                readings.append(latest)
            }
        }
        points = readings.sorted { ($0.time, $0.seq) < ($1.time, $1.seq) }.compactMap(GlucosePoint.init)
        disputedCount = try Int.fetchOne(db, sql: "SELECT count(*) FROM glucose_reading WHERE disputed = 1") ?? 0
        deliveredThrough = try Int64.fetchOne(db, sql: "SELECT cgm_delivered_through FROM glucose_state WHERE id = 1")
            .map(Date.init(milliseconds:))
    }
}

extension GlucosePoint {
    /// A stored reading as the rules see it; nil for a kind that is not a provenance.
    public init?(_ reading: Reading) {
        guard let provenance = Provenance(rawValue: reading.kind) else { return nil }
        self.init(time: reading.time, mmol: reading.value, provenance: provenance, seq: reading.seq)
    }
}
