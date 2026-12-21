import Foundation
import GRDB
import MedataKit
import Platform
import Records

/// The database the size tests run against (records design, Testing Strategy): 1,000,000 `cgm`
/// readings, one a minute back from the present moment, 20,000 other records spread across the
/// same span, and the calendar month before this one padded to 45,000 readings. It has the app's
/// schema and nothing else, so the app opens a copy of it on the phone without erasing it.
enum EventSeeder {
    static let readings = 1_000_000
    static let events = 20_000
    static let monthReadings = 45_000
    /// Doses that hold a snapshot of their calculation, each naming three other records and a reading.
    static let snapshots = 1_000

    /// Where each run leaves a copy of its database for the checks on the phone (records design,
    /// Testing Strategy): `$TMPDIR/MedataSizeTests/seeded/medata.sqlite`, replaced by the next run.
    static let kept = FileManager.default.temporaryDirectory.appending(path: "MedataSizeTests/seeded", directoryHint: .isDirectory)

    struct Seeded: Sendable {
        /// The directory a `Storage` opens.
        let directory: URL
        /// The time of the newest reading.
        let now: Date
        let calendar: Calendar
        /// The padded month.
        let month: Period
    }

    /// The database, built the first time it is asked for in a folder of this process, which is
    /// removed when the tests end; a run beside this one cannot remove it. A test works on a copy
    /// of its directory, which the file system makes without copying the bytes.
    static let seeded = Result { try seed() }

    private static var directory: URL {
        FileManager.default.temporaryDirectory.appending(path: "MedataSizeTests-\(getpid())", directoryHint: .isDirectory)
    }

    /// `note` and `reading_note` stand for what modules not yet built keep about a record: every
    /// event has a note and every hundredth reading one. A test that deletes adds them to its own
    /// copy, after `Storage` has opened it.
    static func addDependents(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE note (event TEXT PRIMARY KEY REFERENCES event(id) ON DELETE CASCADE, text TEXT NOT NULL);
            CREATE TABLE reading_note (reading_seq INTEGER PRIMARY KEY REFERENCES reading(seq) ON DELETE CASCADE, text TEXT NOT NULL);
            INSERT INTO note (event, text) SELECT id, 'note' FROM event;
            INSERT INTO reading_note (reading_seq, text) SELECT seq, 'note' FROM reading WHERE seq % 100 = 0;
            """)
    }

    /// What dosing keeps about a record (dosing design, Data Models): every twentieth dose has a
    /// snapshot that names the meal, the intake and the dose before it and one reading; as many
    /// other doses have a link to a schedule, and every thousandth reading a `noeat` row.
    private static func addDosing(_ db: Database) throws {
        let id = "printf('00000000-0000-4000-8000-%012X', "
        try db.execute(sql: """
            WITH RECURSIVE n(i) AS (SELECT 2 UNION ALL SELECT i + 20 FROM n WHERE i + 20 < \(events))
            INSERT INTO dose_snapshot (event_id, reading_seq, rule_version, reference_time, suggested_units, working)
            SELECT \(id)i), i * 50 + 1, 1, 0, 5, '{"suggested":5}' FROM n;

            INSERT INTO dose_snapshot_name (snapshot_id, event_id)
            SELECT s.event_id, \(id)e.seq - 1 - back.value) FROM dose_snapshot s JOIN event e ON e.id = s.event_id
            JOIN json_each('[1,2,4]') back WHERE e.seq - 1 - back.value >= 0;

            WITH RECURSIVE n(i) AS (SELECT 6 UNION ALL SELECT i + 20 FROM n WHERE i + 20 < \(events))
            INSERT INTO insulin_schedule_link (event_id, schedule_id, due)
            SELECT \(id)i), '00000000-0000-4000-8000-00000000000A', 0 FROM n;

            INSERT INTO low_dismissal (reading_seq, time) SELECT seq, time FROM reading WHERE seq % 1000 = 0;
            """)
    }

    private static func seed() throws -> Seeded {
        try? FileManager.default.removeItem(at: directory)
        atexit { try? FileManager.default.removeItem(at: EventSeeder.directory) }
        let storage = try Storage(directory: directory, schema: Schema.all)
        let calendar = Calendar.medata(zone: TimeZone(identifier: "Europe/Dublin") ?? .gmt)
        // A whole minute, so every reading is on one.
        let nowMs = Int64(Date.now.timeIntervalSince1970 / 60) * 60_000
        let now = Date(timeIntervalSince1970: Double(nowMs) / 1000)
        let month = Period(.month, containing: now, calendar: calendar).previous
        let monthStart = Int64(month.interval.start.timeIntervalSince1970 * 1000)
        let monthEnd = Int64(month.interval.end.timeIntervalSince1970 * 1000)

        try storage.database.write { db in
            // Oldest first, as a sensor would have written them.
            try db.execute(sql: """
                INSERT INTO reading (time, value, kind, mark, zone, zone_offset)
                WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i < \(readings - 1))
                SELECT \(nowMs) - (\(readings - 1) - i) * 60000, 4.0 + (i % 80) / 10.0, 'cgm', 'sensor', 'Europe/Dublin', 0 FROM n
                """)
            // Half a minute off the readings' times, so each pads the month by one.
            let inMonth = try Int.fetchOne(db, sql: "SELECT count(*) FROM reading WHERE time >= ? AND time < ?", arguments: [monthStart, monthEnd]) ?? 0
            try db.execute(sql: """
                INSERT INTO reading (time, value, kind, mark, zone, zone_offset)
                WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i < \(monthReadings - inMonth - 1))
                SELECT \(monthStart) + 30000 + i * 60000, 6.0, 'cgm', 'sensor', 'Europe/Dublin', 0 FROM n
                """)

            // Meals, intakes, doses and activities in turn, evenly across the readings' span.
            let step = Int64(readings) * 60_000 / Int64(events)
            try db.execute(sql: """
                INSERT INTO event (id, type, time, zone, zone_offset, value, kind, mark, detail)
                WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i < \(events - 1))
                SELECT printf('00000000-0000-4000-8000-%012X', i),
                    CASE i % 4 WHEN 0 THEN 'meal' WHEN 1 THEN 'intake' WHEN 2 THEN 'insulin' ELSE 'activity' END,
                    \(nowMs) - (\(events - 1) - i) * \(step) - 20000, 'Europe/Dublin', 0,
                    CASE i % 4 WHEN 0 THEN 40.0 + i % 30 WHEN 1 THEN 30.0 WHEN 2 THEN 1.0 + i % 12 ELSE 45.0 END,
                    CASE i % 4 WHEN 2 THEN 'bolus' WHEN 3 THEN 'walk' END,
                    CASE i % 4 WHEN 0 THEN NULL ELSE 'manual' END,
                    CASE i % 4 WHEN 0 THEN '{"plate_g":214}' END
                FROM n
                """)
            try addDosing(db)
        }
        try storage.database.close()
        try keep()
        return Seeded(directory: directory, now: now, calendar: calendar, month: month)
    }

    /// Copies the database to `kept` and moves its write-ahead log into `medata.sqlite` there, so
    /// that one file is whole. The tests' own copies keep the log: opening one reads it, which
    /// leaves the pages the timed reads use in memory. With the log moved in, the count of 10.12
    /// read them from disk and took about 350 ms on the Mac rather than 50 ms.
    private static func keep() throws {
        try? FileManager.default.removeItem(at: kept)
        try FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: directory, to: kept)
        let copy = try DatabaseQueue(path: kept.appending(path: "medata.sqlite").path)
        try copy.writeWithoutTransaction { _ = try $0.checkpoint(.truncate) }
        try copy.close()
    }
}
