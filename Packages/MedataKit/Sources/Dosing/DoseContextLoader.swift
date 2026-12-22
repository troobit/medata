import Foundation
import GRDB
import Records

/// What dosing reads from a module it cannot import. `MedataKit` makes the app's one at launch.
public struct DoseSources: Sendable {
    /// Current glucose at an instant, of any age (glucose 8.1); the calculation applies its own
    /// limit (4.1). It is given the `Database` of the read in progress, so one transaction sees one
    /// state of the records and an observation of that read follows the readings too.
    public var currentGlucose: @Sendable (Database, Date) throws -> GlucoseReading?

    public init(currentGlucose: @escaping @Sendable (Database, Date) throws -> GlucoseReading?) {
        self.currentGlucose = currentGlucose
    }
}

/// The one read behind a suggested dose: recorded events and settings, and nothing worked out
/// earlier (dosing 1.6, 5.7).
public struct DoseContextLoader: Sendable {
    let log: EventLog
    let sources: DoseSources
    let settings: InsulinSettingsStore

    public init(log: EventLog, sources: DoseSources, settings: InsulinSettingsStore = InsulinSettingsStore()) {
        self.log = log
        self.sources = sources
        self.settings = settings
    }

    /// Everything a dose at `reference` is worked out from but its subject, which is nil. The
    /// windows are as long as the calculation can reach and no longer, so the read does not grow
    /// with the events stored (6.6); the calculation decides which of them count.
    public func load(_ db: Database, reference: LocalInstant) throws -> DoseInputs {
        let settings = settings.read().dose
        /// The events timed from one count of milliseconds before the reference to another after it.
        func events(_ streams: Set<RecordStream>, before: Int64, after: Int64) throws -> [Event] {
            let instant = reference.instant.milliseconds
            // The log's reads end before their bound, so the bound is the millisecond after the last.
            return try log.events(in: streams, from: Date(milliseconds: instant - before), to: Date(milliseconds: instant + after + 1), in: db)
        }
        // A bolus beside the oldest meal that counts, or the newest, still decides whether one was
        // recorded for it (7.11, 14.2).
        let (duration, beside) = (DoseCalculator.duration, DoseCalculator.beside)
        let doses = try events([.insulin, .meal, .intake], before: duration + beside, after: beside)
        // The oldest meal that counts has a reduction of its own, from the lookback before it (5.4).
        let lookback = DoseCalculator.milliseconds(minutes: Int64(settings.lookbackHours) * 60)
        let activities = try events([.activity], before: duration + lookback, after: 0)
        return DoseInputs(
            subject: nil, reference: reference, settings: settings, glucose: try sources.currentGlucose(db, reference.instant),
            boluses: doses.compactMap(Bolus.init), carbohydrate: doses.compactMap(CarbohydrateEvent.init),
            activities: activities.compactMap(Activity.init)
        )
    }
}
