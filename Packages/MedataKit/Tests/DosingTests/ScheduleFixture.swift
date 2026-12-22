import Foundation
import GRDB
import MedataKit
import Platform
import Records
import Synchronization
import Testing
@testable import Dosing

/// A value a test changes while the store's closures read it.
final class Box<Value: Sendable>: Sendable {
    private let state: Mutex<Value>

    init(_ value: Value) {
        state = Mutex(value)
    }

    var value: Value {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }
}

let dublin = TimeZone(identifier: "Europe/Dublin") ?? .gmt

/// An instant `day` days after 2027-01-15, at a UTC time of day. Dublin is on UTC that month.
func utc(_ day: Int = 0, _ hour: Int, _ minute: Int = 0) -> Date {
    midnight + Double((day * 24 + hour) * 60 + minute) * 60
}

/// A scheduled dose as a stored one would be, with the fields only the store writes.
func schedule(
    _ number: Int = 1, _ hour: Int = 7, _ minute: Int = 30, units: Int = 15, kind: InsulinKind = .basal, isOn: Bool = true,
    from effectiveFrom: Date? = midnight, logged loggedThrough: Date? = nil
) -> ScheduledDose {
    var dose = ScheduledDose(id: id(number), minuteOfDay: hour * 60 + minute, units: units, kind: kind, isOn: isOn)
    dose.effectiveFrom = effectiveFrom
    dose.loggedThrough = loggedThrough
    return dose
}

/// A database, insulin settings and a scheduled-dose store of the test's own, with the clock and
/// the zone in the test's hands. The clock starts at 08:00 on 2027-01-15 in Dublin.
@MainActor
final class ScheduleFixture {
    let storage: Storage
    let log: EventLog
    let settings: InsulinSettingsStore
    let deletion: RecordDeletion
    let clock = Box(utc(0, 8))
    let zone = Box(dublin)
    /// How often the store's after-change closure ran.
    let changes = Box(0)
    /// The lines a store made by `makeStore` logs.
    let lines = Box<[String]>([])
    let defaults: UserDefaults
    private let directory = FileManager.default.temporaryDirectory.appending(path: "ScheduleTests-\(UUID())")
    private let suite = "ScheduleTests-\(UUID())"

    init() throws {
        storage = try Storage(directory: directory, schema: [EventLog.schema, DosingSchema.create])
        log = EventLog(storage: storage)
        defaults = try #require(UserDefaults(suiteName: suite))
        settings = InsulinSettingsStore(defaults: defaults)
        deletion = RecordDeletion(
            storage: storage, log: log, artefacts: ArtefactStore(directory: directory),
            developerMode: DeveloperMode(defaults: defaults),
            exportDirectory: directory.appending(path: "export", directoryHint: .isDirectory)
        )
    }

    deinit {
        try? storage.database.close()
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// A store over the fixture's defaults; each call is a new one, as a new launch makes.
    func makeStore() -> ScheduledDoseStore {
        let clock = clock, zone = zone, changes = changes, lines = lines
        return ScheduledDoseStore(
            storage: storage, log: log, settings: settings, defaults: defaults,
            now: { clock.value }, zone: { zone.value }, afterChange: { changes.value += 1 },
            diagnostics: Log(category: "dosing") { _, line in lines.value.append(line) }
        )
    }

    /// The outstanding occurrences at the fixture's clock.
    func outstanding(_ store: ScheduledDoseStore) throws -> [Occurrence] {
        let now = clock.value
        return try storage.database.read { try store.outstanding(at: now, in: $0) }
    }

    /// Every insulin event, earliest first.
    func doses() throws -> [Event] {
        try storage.database.read { try log.events(in: [.insulin], from: utc(-10, 0), to: utc(4000, 0), in: $0) }
    }

    struct Link: Equatable {
        var event: UUID
        var schedule: UUID
        var due: Date
    }

    func links() throws -> [Link] {
        try storage.database.read { db in
            try Row.fetchAll(db, sql: "SELECT event_id, schedule_id, due FROM insulin_schedule_link ORDER BY due").map { row in
                Link(
                    event: try #require(UUID(uuidString: row["event_id"])),
                    schedule: try #require(UUID(uuidString: row["schedule_id"])),
                    due: Date(timeIntervalSince1970: Double(row["due"] as Int64) / 1000)
                )
            }
        }
    }

    /// Deletes one insulin dose as the app does.
    func delete(_ dose: Event) async throws {
        try await deletion.delete(.rows(events: [dose.seq], readings: []))
    }
}
