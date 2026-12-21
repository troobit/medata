import Foundation
import GRDB
import Records

/// What dosing reads from modules it cannot import. `MedataKit` builds one at launch and passes
/// it in; every type in it is dosing's own (dosing design, Data that crosses module boundaries).
public struct DoseSources: Sendable {
    /// Current glucose at an instant, of any age (glucose 8.1); the calculation applies its own
    /// 30-minute limit (4.1). It takes the `Database` of the read in progress, so one transaction
    /// sees one state of the records and an observation of that read follows the readings too.
    public var currentGlucose: @Sendable (Database, Date) throws -> GlucoseReading?

    public init(currentGlucose: @escaping @Sendable (Database, Date) throws -> GlucoseReading?) {
        self.currentGlucose = currentGlucose
    }
}

/// Everything `DoseInputs` holds except the subject, as one read found it.
public struct DoseContext: Equatable, Sendable {
    public var reference: LocalInstant
    public var settings: DoseSettings
    public var glucose: GlucoseReading?
    public var boluses: [Bolus]
    public var carbohydrate: [CarbohydrateEvent]
    public var activities: [Activity]

    /// What the calculation takes for `subject`; nil is a correction.
    public func inputs(subject: Subject?) -> DoseInputs {
        DoseInputs(
            subject: subject, reference: reference, settings: settings, glucose: glucose, boluses: boluses,
            carbohydrate: carbohydrate, activities: activities
        )
    }
}

/// The one read that fills `DoseInputs` from the database (1.6, 1.7, 5.7). It hands the
/// calculation supersets of the events; every window, exclusion and rounding of the dose rule is
/// applied there. The windows are bounded, so the read does not grow with the records stored (6.6).
public struct DoseContextLoader: Sendable {
    /// Minutes before the reference instant from which boluses, meals and intakes are loaded:
    /// the 360 the two sums reach back, and the 45 within which a bolus and food belong together.
    static let before = InsulinCurve.duration + DoseCalculator.pairing
    /// Minutes after it to which they are loaded.
    static let after = DoseCalculator.pairing

    /// The insulin settings the read takes as stored. The suggested-dose model listens to its changes.
    public let settings: InsulinSettingsStore
    private let sources: DoseSources
    /// The app's one event log, which the insulin sheet and the dose saver also read through.
    let log: EventLog

    public init(sources: DoseSources, log: EventLog, settings: InsulinSettingsStore) {
        self.sources = sources
        self.log = log
        self.settings = settings
    }

    /// Reads on `db`, so a caller's transaction sees one state of the records. Both ends of each
    /// window are included.
    public func load(_ db: Database, reference: LocalInstant) throws -> DoseContext {
        let settings = settings.read().dose
        let at = reference.instant
        // The log's reads end before their bound, so the bound is the millisecond after the window's end.
        let millisecond = 0.001
        let events = try log.events(
            in: [.insulin, .meal, .intake], from: at - Self.before * 60, to: at + Self.after * 60 + millisecond, in: db
        )
        // An intake at the far end of the sums' reach has its own lookback before it.
        let activities = try log.events(
            in: [.activity], from: at - (InsulinCurve.duration + Double(settings.lookbackHours) * 60) * 60, to: at + millisecond, in: db
        )

        var context = DoseContext(
            reference: reference, settings: settings, glucose: try sources.currentGlucose(db, at),
            boluses: [], carbohydrate: [], activities: []
        )
        for event in events {
            let time = LocalInstant(event.time, utcOffsetMinutes: event.zoneOffset)
            let whole = event.value.map { Int($0.rounded()) }
            switch event.type {
            case .insulin:
                // Basal doses are never loaded (5.3).
                if event.kind == InsulinKind.bolus.rawValue, let whole {
                    context.boluses.append(Bolus(id: event.id, time: time, units: whole))
                }
            case .meal:
                context.carbohydrate.append(CarbohydrateEvent(id: event.id, kind: .meal, time: time, grams: whole))
            default:
                context.carbohydrate.append(CarbohydrateEvent(id: event.id, kind: .intake, time: time, grams: whole))
            }
        }
        context.activities = activities.compactMap { event in
            event.kind.map { Activity(id: event.id, kind: $0, time: LocalInstant(event.time, utcOffsetMinutes: event.zoneOffset)) }
        }
        return context
    }
}
