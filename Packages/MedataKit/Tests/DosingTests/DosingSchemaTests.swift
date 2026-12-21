import Foundation
import GRDB
import MedataKit
import Platform
import Records
import Testing
@testable import Dosing

/// Dosing's tables and what a deletion or an edit of a record does to them (dosing 9.4, 9.5,
/// 13.1, 13.4, 15.4). Rows are written with plain SQL; `InsulinDoseSaver` has its own tests.
@MainActor
final class DosingSchemaTests {
    /// How a record is deleted: by its row, by a span of dates that holds it, or with every record.
    enum Scope: CaseIterable {
        case rows, dates, all
    }

    private let directory = FileManager.default.temporaryDirectory.appending(path: "DosingSchemaTests-\(UUID())")
    private let suite = "DosingSchemaTests-\(UUID())"
    private let storage: Storage
    private let log: EventLog
    private let deletion: RecordDeletion
    private let time = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        storage = try Storage(directory: directory, schema: [EventLog.schema, DosingSchema.create])
        log = EventLog(storage: storage)
        deletion = RecordDeletion(
            storage: storage, log: log, artefacts: ArtefactStore(directory: directory),
            developerMode: DeveloperMode(defaults: try #require(UserDefaults(suiteName: suite))),
            exportDirectory: directory.appending(path: "export", directoryHint: .isDirectory)
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // MARK: Schema

    @Test func theSchemaHoldsTheFourTablesTwoIndicesAndTheTrigger() throws {
        let names = try read { db in
            try Row.fetchAll(db, sql: "SELECT type, name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'")
                .map { "\($0["type"] as String) \($0["name"] as String)" }
        }
        for name in [
            "table insulin_schedule_link", "table dose_snapshot", "table dose_snapshot_name", "table low_dismissal",
            "index dose_snapshot_reading", "index dose_snapshot_name_event", "trigger dose_snapshot_named_deleted",
        ] {
            #expect(names.contains(name), "\(name)")
        }
    }

    @Test func allFourTablesAreRecordsInTheCatalogue() {
        for table in Self.tables {
            #expect(SchemaCatalogue.tables[table] == .records, "\(table)")
        }
    }

    // MARK: Deleting the dose (13.1)

    @Test(arguments: Scope.allCases)
    func deletingADoseRemovesItsSnapshotNamesAndLinkAndNoOtherEvent(scope: Scope) async throws {
        let meal = try insert(.meal, minutes: -120)
        let dose = try insert(.insulin, minutes: 0)
        let other = try insert(.insulin, minutes: -180)
        try snapshot(of: dose, naming: [meal])
        try link(dose)
        try snapshot(of: other, naming: [])
        try link(other)

        try await delete(events: [dose], scope)

        if scope == .all {
            #expect(try rows().values.allSatisfy { $0 == 0 })
            #expect(try events().isEmpty)
        } else {
            #expect(try rows() == ["insulin_schedule_link": 1, "dose_snapshot": 1, "dose_snapshot_name": 0, "low_dismissal": 0])
            #expect(try snapshots() == [other.id])
            #expect(try events() == [other.id, meal.id])
        }
    }

    /// A later dose's snapshot names an earlier bolus as insulin on board (13.1).
    @Test func deletingADoseRemovesEverySnapshotThatNamesItAndKeepsTheirDoses() async throws {
        let earlier = try insert(.insulin, minutes: -120)
        let later = try insert(.insulin, minutes: 0)
        try snapshot(of: earlier, naming: [])
        try snapshot(of: later, naming: [earlier])
        try link(later)

        try await delete(events: [earlier], .rows)

        #expect(try snapshots().isEmpty)
        #expect(try events() == [later.id])
        #expect(try rows()["insulin_schedule_link"] == 1)
    }

    // MARK: Deleting a named record (13.4)

    @Test(arguments: Scope.allCases)
    func deletingANamedEventRemovesEverySnapshotNamingItWholeAndNothingElse(scope: Scope) async throws {
        let meal = try insert(.meal, minutes: -300)
        let walk = try insert(.activity, minutes: -200)
        let intake = try insert(.intake, minutes: -100)
        let first = try insert(.insulin, minutes: -90)
        let second = try insert(.insulin, minutes: -80)
        let third = try insert(.insulin, minutes: -70)
        try snapshot(of: first, naming: [meal, walk, intake])
        try link(first)
        try snapshot(of: second, naming: [meal, intake])
        try snapshot(of: third, naming: [walk, intake])

        try await delete(events: [meal], scope)

        if scope == .all {
            #expect(try rows().values.allSatisfy { $0 == 0 })
        } else {
            // The trigger fired from the cascade: the snapshots that named the meal are gone
            // with all their names, and the one that did not is whole.
            #expect(try snapshots() == [third.id])
            #expect(try names() == [third.id: [walk.id, intake.id]])
            #expect(try rows()["insulin_schedule_link"] == 1)
            #expect(try events() == [walk.id, intake.id, first.id, second.id, third.id])
        }
    }

    @Test(arguments: Scope.allCases)
    func deletingTheReadingASnapshotUsedRemovesTheSnapshotAndKeepsItsDose(scope: Scope) async throws {
        let used = try insertReading(minutes: -5)
        let unused = try insertReading(minutes: -300)
        let intake = try insert(.intake, minutes: -400)
        let dose = try insert(.insulin, minutes: -200)
        let other = try insert(.insulin, minutes: -190)
        try snapshot(of: dose, naming: [intake], reading: used)
        try link(dose)
        try snapshot(of: other, naming: [intake], reading: unused)

        try await delete(readings: [used], scope)

        if scope == .all {
            #expect(try rows().values.allSatisfy { $0 == 0 })
        } else {
            #expect(try snapshots() == [other.id])
            #expect(try names() == [other.id: [intake.id]])
            #expect(try rows()["insulin_schedule_link"] == 1)
            #expect(try events() == [intake.id, dose.id, other.id])
        }
    }

    @Test(arguments: Scope.allCases)
    func deletingAReadingRemovesTheNoeatRowKeyedByIt(scope: Scope) async throws {
        let low = try insertReading(minutes: -5)
        let kept = try insertReading(minutes: -300)
        try write { db in
            for reading in [low, kept] {
                try db.execute(
                    sql: "INSERT INTO low_dismissal (reading_seq, time) VALUES (?, ?)",
                    arguments: [reading.seq, Int64(reading.time.timeIntervalSince1970 * 1000)]
                )
            }
        }

        try await delete(readings: [low], scope)

        let left = try read { try Int64.fetchAll($0, sql: "SELECT reading_seq FROM low_dismissal") }
        #expect(left == (scope == .all ? [] : [kept.seq]))
    }

    // MARK: Editing (9.4, 9.5)

    @Test func updatingADoseOrANamedEventLeavesAllFourTablesAsTheyWere() throws {
        let reading = try insertReading(minutes: -5)
        var meal = try insert(.meal, minutes: -60)
        var dose = try insert(.insulin, minutes: 0)
        try snapshot(of: dose, naming: [meal], reading: reading)
        try link(dose)
        try write { try $0.execute(sql: "INSERT INTO low_dismissal (reading_seq, time) VALUES (?, 1)", arguments: [reading.seq]) }
        let before = try contents()

        dose.value = 9
        dose.kind = "basal"
        dose.time = time - 600
        meal.value = 80
        meal.time = time - 7200
        try write { db in
            try log.update(dose, in: db)
            try log.update(meal, in: db)
        }

        #expect(try contents() == before)
        #expect(try read { try self.log.event(dose.id, in: $0) }?.value == 9)
    }

    // MARK: Helpers

    private static let tables = ["insulin_schedule_link", "dose_snapshot", "dose_snapshot_name", "low_dismissal"]

    private func insert(_ type: EventType, minutes: Double) throws -> Event {
        try write { db in
            try log.insert(EventDraft(type: type, time: time + minutes * 60, value: 5, kind: type == .insulin ? "bolus" : nil), in: db)
        }
    }

    private func insertReading(minutes: Double) throws -> Reading {
        try write { db in
            try log.insert([ReadingDraft(time: time + minutes * 60, value: 9.5, kind: "cgm", mark: "sensor")], in: db)[0]
        }
    }

    private func snapshot(of dose: Event, naming named: [Event], reading: Reading? = nil) throws {
        try write { db in
            try db.execute(
                sql: """
                    INSERT INTO dose_snapshot (event_id, reading_seq, rule_version, reference_time, suggested_units, working)
                    VALUES (?, ?, 1, ?, 5, '{"suggested":5}')
                    """,
                arguments: [dose.id.uuidString, reading?.seq, Int64(dose.time.timeIntervalSince1970 * 1000)]
            )
            for event in named {
                try db.execute(
                    sql: "INSERT INTO dose_snapshot_name (snapshot_id, event_id) VALUES (?, ?)",
                    arguments: [dose.id.uuidString, event.id.uuidString]
                )
            }
        }
    }

    private func link(_ dose: Event) throws {
        try write { db in
            try db.execute(
                sql: "INSERT INTO insulin_schedule_link (event_id, schedule_id, due) VALUES (?, ?, ?)",
                arguments: [dose.id.uuidString, UUID().uuidString, Int64(dose.time.timeIntervalSince1970 * 1000)]
            )
        }
    }

    /// Deletes the records through `RecordDeletion`, as every deletion in the app does. The date
    /// scope is the span of the records named, which in these tests holds no other record.
    private func delete(events: [Event] = [], readings: [Reading] = [], _ scope: Scope) async throws {
        let upTo = try read { try log.highWater(in: $0) }
        switch scope {
        case .rows:
            try await deletion.delete(.rows(events: Set(events.map(\.seq)), readings: Set(readings.map(\.seq))))
        case .dates:
            let times = events.map(\.time) + readings.map(\.time)
            let from = try #require(times.min()), to = try #require(times.max())
            try await deletion.delete(.dates(from: from, to: to + 1, upTo: upTo))
        case .all:
            try await deletion.delete(.all(upTo: upTo))
        }
    }

    private func rows() throws -> [String: Int] {
        try read { db in
            var rows: [String: Int] = [:]
            for table in Self.tables {
                rows[table] = try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)")
            }
            return rows
        }
    }

    /// Every row of the four tables, as text.
    private func contents() throws -> [String: [String]] {
        try read { db in
            var contents: [String: [String]] = [:]
            for table in Self.tables {
                contents[table] = try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY 1, 2").map(\.description)
            }
            return contents
        }
    }

    /// The stored events' identities, oldest first.
    private func events() throws -> [UUID] {
        try read { try String.fetchAll($0, sql: "SELECT id FROM event ORDER BY time") }.compactMap(UUID.init(uuidString:))
    }

    /// The doses that have a snapshot, oldest first.
    private func snapshots() throws -> [UUID] {
        try read { db in
            try String.fetchAll(db, sql: "SELECT s.event_id FROM dose_snapshot s JOIN event e ON e.id = s.event_id ORDER BY e.time")
        }.compactMap(UUID.init(uuidString:))
    }

    /// What each snapshot names, oldest named record first.
    private func names() throws -> [UUID: [UUID]] {
        let rows = try read { db in
            try Row.fetchAll(db, sql: """
                SELECT n.snapshot_id, n.event_id FROM dose_snapshot_name n JOIN event e ON e.id = n.event_id ORDER BY e.time
                """)
        }
        var names: [UUID: [UUID]] = [:]
        for row in rows {
            guard let snapshot = UUID(uuidString: row["snapshot_id"]), let event = UUID(uuidString: row["event_id"]) else { continue }
            names[snapshot, default: []].append(event)
        }
        return names
    }

    /// The synchronous read and write, which an asynchronous test would otherwise have to await.
    private func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    @discardableResult
    private func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }
}
