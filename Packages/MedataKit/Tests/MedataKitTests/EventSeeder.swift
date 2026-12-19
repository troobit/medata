import Foundation
import GRDB
import MedataKit
import Platform
import Records

/// The database the size tests run against (records design, Testing Strategy): 1,000,000 `cgm`
/// readings, one a minute back from the present moment, 20,000 other records spread across the
/// same span, and the calendar month before this one padded to 45,000 readings.
///
/// No module but Records has a schema yet, so `note` and `reading_note` stand for the tables
/// other modules keep about a record: every event has a note and every hundredth reading one.
enum EventSeeder {
    static let readings = 1_000_000
    static let events = 20_000
    static let monthReadings = 45_000

    static let schema = Schema.all + [dependents]

    struct Seeded: Sendable {
        /// The directory a `Storage` opens.
        let directory: URL
        /// The time of the newest reading.
        let now: Date
        let calendar: Calendar
        /// The padded month.
        let month: Period
    }

    /// The database, built the first time it is asked for and removed when the tests end. A test
    /// works on a copy of its directory, which the file system makes without copying the bytes.
    static let seeded = Result { try seed() }

    private static var directory: URL {
        FileManager.default.temporaryDirectory.appending(path: "MedataSizeTests-\(getpid())", directoryHint: .isDirectory)
    }

    @Sendable private static func dependents(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE note (event TEXT PRIMARY KEY REFERENCES event(id) ON DELETE CASCADE, text TEXT NOT NULL);
            CREATE TABLE reading_note (reading_seq INTEGER PRIMARY KEY REFERENCES reading(seq) ON DELETE CASCADE, text TEXT NOT NULL);
            """)
    }

    private static func seed() throws -> Seeded {
        try? FileManager.default.removeItem(at: directory)
        atexit { try? FileManager.default.removeItem(at: EventSeeder.directory) }
        let storage = try Storage(directory: directory, schema: schema)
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
            try db.execute(sql: "INSERT INTO reading_note (reading_seq, text) SELECT seq, 'note' FROM reading WHERE seq % 100 = 0")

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
            try db.execute(sql: "INSERT INTO note (event, text) SELECT id, 'note' FROM event")
        }
        try storage.database.close()
        return Seeded(directory: directory, now: now, calendar: calendar, month: month)
    }
}
