import Foundation
import GRDB
import MedataKit
import Records
import Testing
@testable import Dosing

/// Dosing's tables and what a deletion takes from them (dosing 13.1, 13.4, 15.4; dosing design, Data Models).
@MainActor
struct DosingSchemaTests {
    private let database: DosingDatabase
    private static let tables = ["insulin_schedule_link", "dose_snapshot", "dose_snapshot_name", "low_dismissal"]

    init() throws {
        database = try DosingDatabase()
    }

    // MARK: Schema

    @Test func theTablesTheIndicesAndTheTriggerExist() throws {
        for table in Self.tables {
            #expect(try database.read { try $0.tableExists(table) }, "\(table)")
            #expect(SchemaCatalogue.tables[table] == .records, "\(table)")
        }
        let objects = try database.read { db in
            try String.fetchSet(db, sql: """
                SELECT type || ' ' || name || ' ' || tbl_name FROM sqlite_master
                WHERE type IN ('index', 'trigger') AND sql IS NOT NULL AND (tbl_name LIKE 'dose_%' OR tbl_name LIKE 'insulin_%' OR tbl_name LIKE 'low_%')
                """)
        }
        #expect(objects == [
            "index dose_snapshot_reading dose_snapshot", "index dose_snapshot_name_event dose_snapshot_name",
            "trigger dose_snapshot_named_deleted dose_snapshot_name",
        ])
        #expect(try database.read { try Bool.fetchOne($0, sql: "SELECT wr FROM pragma_table_list('dose_snapshot_name')") } == true)
    }

    @Test func eachTableNamesItsOwnersWithACascade() throws {
        func owners(_ table: String) throws -> Set<String> {
            try database.read { db in
                Set(try Row.fetchAll(db, sql: "SELECT * FROM pragma_foreign_key_list('\(table)')").map { row in
                    "\(row["from"] as String) → \(row["table"] as String).\(row["to"] as String) \(row["on_delete"] as String)"
                })
            }
        }
        #expect(try owners("insulin_schedule_link") == ["event_id → event.id CASCADE"])
        #expect(try owners("dose_snapshot") == ["event_id → event.id CASCADE", "reading_seq → reading.seq CASCADE"])
        #expect(try owners("dose_snapshot_name") == ["snapshot_id → dose_snapshot.event_id CASCADE", "event_id → event.id CASCADE"])
        #expect(try owners("low_dismissal") == ["reading_seq → reading.seq CASCADE"])
    }

    // MARK: Deletion

    /// The records of one fixture. The first two doses' snapshots name the meal, the intake, the
    /// activity, the earlier bolus and `reading`; the third names the other intake and the other reading.
    enum Stored: Int, CaseIterable, Sendable {
        case dose, second, third, meal, intake, activity, earlier, otherIntake, reading, otherReading

        var time: Date { base + Double(rawValue) * 60 }
        var isReading: Bool { self == .reading || self == .otherReading }
        static let doses: [Stored] = [.dose, .second, .third]
    }

    enum Scope: CaseIterable, Sendable {
        case rows, dates, all
    }

    private struct Fixture {
        var events: [Stored: Event] = [:]
        var readings: [Stored: Reading] = [:]
        /// The scope that holds `target` and nothing else.
        var scope: DeletionScope
    }

    /// Stores the fixture with `target` first, so that a high-water mark read after it holds it alone.
    private func store(target: Stored, scope: Scope) throws -> Fixture {
        var fixture = Fixture(scope: .rows(events: [], readings: []))
        for stored in [target] + Stored.allCases.filter({ $0 != target }) {
            switch stored {
            case .reading, .otherReading: fixture.readings[stored] = try database.insertReading(at: stored.time)
            case .meal: fixture.events[stored] = try database.insert(.meal, at: stored.time, value: 60)
            case .intake, .otherIntake: fixture.events[stored] = try database.insert(.intake, at: stored.time, value: 20)
            case .activity: fixture.events[stored] = try database.insert(.activity, at: stored.time, kind: "run")
            case .dose, .second, .third, .earlier: fixture.events[stored] = try database.insert(.insulin, at: stored.time, value: 4, kind: "bolus")
            }
            guard stored == target else { continue }
            fixture.scope = switch scope {
            case .rows: .rows(
                events: Set(fixture.events[target].map { [$0.seq] } ?? []), readings: Set(fixture.readings[target].map { [$0.seq] } ?? [])
            )
            case .dates: .dates(from: target.time, to: target.time + 0.001, upTo: try database.read { try database.log.highWater(in: $0) })
            case .all: .all(upTo: try database.read { try database.log.highWater(in: $0) })
            }
        }

        try database.write { db in
            for dose in Stored.doses {
                let id = try #require(fixture.events[dose]).id.uuidString
                let names: [Stored] = dose == .third ? [.otherIntake] : [.meal, .intake, .activity, .earlier]
                let reading = try #require(fixture.readings[dose == .third ? .otherReading : .reading])
                try db.execute(
                    sql: "INSERT INTO dose_snapshot (event_id, reading_seq, rule_version, reference_time, suggested_units, working) VALUES (?, ?, 1, 0, 4, '{}')",
                    arguments: [id, reading.seq]
                )
                for name in names {
                    try db.execute(
                        sql: "INSERT INTO dose_snapshot_name (snapshot_id, event_id) VALUES (?, ?)",
                        arguments: [id, try #require(fixture.events[name]).id.uuidString]
                    )
                }
                try db.execute(
                    sql: "INSERT INTO insulin_schedule_link (event_id, schedule_id, due) VALUES (?, ?, 0)", arguments: [id, UUID().uuidString]
                )
            }
            for reading in fixture.readings.values {
                try db.execute(sql: "INSERT INTO low_dismissal (reading_seq, time) VALUES (?, 0)", arguments: [reading.seq])
            }
        }
        return fixture
    }

    /// The doses whose identity is in a column of a table.
    private func doses(in table: String, _ column: String, of fixture: Fixture) throws -> Set<Stored> {
        let ids = try database.read { try String.fetchSet($0, sql: "SELECT \(column) FROM \(table)") }
        return Set(Stored.doses.filter { dose in fixture.events[dose].map { ids.contains($0.id.uuidString) } ?? false })
    }

    /// Deleting any one record removes its own rows, and whole every snapshot that names it, and
    /// changes nothing else (13.1, 13.4, 15.4).
    @Test(arguments: [Stored.dose, .meal, .intake, .activity, .earlier, .reading], Scope.allCases)
    func aDeletionTakesTheSnapshotsThatNameTheRecordAndNothingElse(target: Stored, scope: Scope) async throws {
        let fixture = try store(target: target, scope: scope)

        try await database.delete(fixture.scope)

        // The records: only the target has gone.
        let events = try database.read { try Int64.fetchSet($0, sql: "SELECT seq FROM event") }
        let readings = try database.read { try Int64.fetchSet($0, sql: "SELECT seq FROM reading") }
        #expect(events == Set(fixture.events.filter { $0.key != target }.values.map(\.seq)))
        #expect(readings == Set(fixture.readings.filter { $0.key != target }.values.map(\.seq)))

        // A dose takes its own snapshot; any other record takes both snapshots that name it.
        let kept: Set<Stored> = target == .dose ? [.second, .third] : [.third]
        #expect(try doses(in: "dose_snapshot", "event_id", of: fixture) == kept)
        #expect(try doses(in: "dose_snapshot_name", "snapshot_id", of: fixture) == kept)
        let names = try database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM dose_snapshot_name") }
        #expect(names == (target == .dose ? 5 : 1))

        // The link goes only with its own dose.
        #expect(try doses(in: "insulin_schedule_link", "event_id", of: fixture) == Set(Stored.doses).subtracting([target]))
        let dismissed = try database.read { try Int64.fetchSet($0, sql: "SELECT reading_seq FROM low_dismissal") }
        #expect(dismissed == readings)
    }

    /// Editing a record touches none of the tables (9.4, 9.5).
    @Test(arguments: [Stored.dose, .intake])
    func anEditOfADoseOrOfANamedRecordLeavesTheTablesAsTheyWere(target: Stored) throws {
        let fixture = try store(target: target, scope: .rows)
        let before = try Self.tables.map(database.rows)

        var event = try #require(fixture.events[target])
        event.time += 3600
        event.value = 9
        try database.write { try database.log.update(event, in: $0) }

        #expect(try Self.tables.map(database.rows) == before)
        #expect(before.allSatisfy { !$0.isEmpty })
    }
}
