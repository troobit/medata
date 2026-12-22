import Foundation
import GRDB
import MedataKit
import Platform
import Records

/// The database the size tests run against (records design, Testing Strategy): 1,000,000 `cgm`
/// readings, one a minute back from the present moment, 20,000 other records spread across the
/// same span, and the calendar month before this one padded to 45,000 readings. Dosing's rows are on
/// a share of them. It has the app's schema and nothing else, so the app opens a copy of it on the
/// phone without erasing it.
enum EventSeeder {
    static let readings = 1_000_000
    static let events = 20_000
    static let monthReadings = 45_000
    /// Boluses with a calculation snapshot and a link to a scheduled dose.
    static let snapshots = 1_000
    /// Readings with a `noeat` choice.
    static let dismissals = 1_000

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

    /// `note` and `reading_note` stand for what the modules with no tables yet will keep about a
    /// record: every event has a note and every hundredth reading one. A test that deletes adds them
    /// to its own copy, after `Storage` has opened it.
    static func addDependents(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE note (event TEXT PRIMARY KEY REFERENCES event(id) ON DELETE CASCADE, text TEXT NOT NULL);
            CREATE TABLE reading_note (reading_seq INTEGER PRIMARY KEY REFERENCES reading(seq) ON DELETE CASCADE, text TEXT NOT NULL);
            INSERT INTO note (event, text) SELECT id, 'note' FROM event;
            INSERT INTO reading_note (reading_seq, text) SELECT seq, 'note' FROM reading WHERE seq % 100 = 0;
            """)
    }

    /// Dosing's rows. Every fifth dose has a snapshot, which names the four events before it (a
    /// bolus, an activity, a meal and an intake) and the reading of its minute.
    private static func addDosing(_ db: Database) throws {
        try db.execute(sql: """
            INSERT INTO dose_snapshot (event_id, reading_seq, rule_version, reference_time, suggested_units, working)
            SELECT id, (SELECT seq FROM reading WHERE kind = 'cgm' AND reading.time <= event.time ORDER BY reading.time DESC LIMIT 1),
                1, time, value, printf('{"text":"%.*c"}', 1500, 'x')
            FROM event WHERE type = 'insulin' AND (seq - 3) % \(events / snapshots) = 0;

            INSERT INTO dose_snapshot_name (snapshot_id, event_id)
            SELECT dose.id, named.id FROM dose_snapshot
            JOIN event AS dose ON dose.id = dose_snapshot.event_id
            JOIN event AS named ON named.seq BETWEEN dose.seq - 4 AND dose.seq - 1;

            INSERT INTO insulin_schedule_link (event_id, schedule_id, due)
            SELECT event_id, '00000000-0000-4000-8000-000000000000', reference_time FROM dose_snapshot;

            INSERT INTO low_dismissal (reading_seq, time)
            SELECT seq, time FROM reading WHERE seq <= \(readings) AND seq % \(readings / dismissals) = 0;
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
