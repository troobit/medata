import Foundation
import GRDB
import Platform
import Records
@testable import MedataKit

/// The size tests' database (records design, Testing Strategy): 1,000,000 `cgm` readings, one a
/// minute back from the present moment; 20,000 other records spread across the same span; and one
/// calendar month padded to 45,000 readings. It has the app's own schema (`Schema.all`), so the
/// file can be copied into the app's container for the checks on the phone.
///
/// No module yet gives a record anything of its own in another table; as one does, it adds those
/// rows here.
enum EventSeeder {
    static let readings = 1_000_000
    static let events = 20_000
    static let monthReadings = 45_000

    struct Seeded: Sendable {
        /// Holds `medata.sqlite`, closed and checkpointed.
        let directory: URL
        let now: Date
        /// The month padded to `monthReadings` readings, about a year back.
        let month: Period
        /// The oldest reading's time.
        let start: Date
    }

    /// `$TMPDIR/MedataSizeTests/seeded/`, replaced at each run and kept after it, for the phone.
    static func seed(now: Date = .now, calendar: Calendar) throws -> Seeded {
        let directory = FileManager.default.temporaryDirectory.appending(path: "MedataSizeTests/seeded", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: directory)
        let storage = try Storage(directory: directory, schema: Schema.all)
        let log = EventLog(storage: storage, zone: { calendar.timeZone })
        let nowMs = Int64((now.timeIntervalSince1970 * 1000).rounded(.down))
        let startMs = nowMs - Int64(readings - 1) * 60_000
        let start = Date(timeIntervalSince1970: Double(startMs) / 1000)
        let month = Period(.month, containing: now.addingTimeInterval(-365 * 86_400), calendar: calendar)
        let zone = calendar.timeZone

        try storage.database.write { db in
            // Oldest first, so `seq` grows with time as it does when readings arrive.
            try db.execute(sql: """
                WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i < ?)
                INSERT INTO reading (time, value, kind, mark, zone, zone_offset)
                SELECT ? + i * 60000, 4.0 + (i % 90) / 10.0, 'cgm', 'libre', ?, ? FROM n
                """, arguments: [readings - 1, startMs, zone.identifier, zone.secondsFromGMT() / 60])

            let spacing = (nowMs - startMs) / Int64(events)
            let drafts = (0 ..< events).map { index in
                let time = Date(timeIntervalSince1970: Double(startMs + Int64(index) * spacing + 17_000) / 1000)
                return draft(index, time: time)
            }
            try log.insert(drafts, in: db)

            // Readings 30 seconds after the month's first ones, until it holds `monthReadings`.
            let bounds: StatementArguments = [
                Int64(month.interval.start.timeIntervalSince1970 * 1000), Int64(month.interval.end.timeIntervalSince1970 * 1000),
            ]
            let inMonth = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM reading WHERE kind = 'cgm' AND time >= ? AND time < ?", arguments: bounds) ?? 0
            try db.execute(sql: """
                INSERT INTO reading (time, value, kind, mark, zone, zone_offset)
                SELECT time + 30000, value, kind, mark, zone, zone_offset FROM reading
                WHERE kind = 'cgm' AND time >= ? AND time < ? ORDER BY time LIMIT ?
                """, arguments: bounds + [monthReadings - inMonth])
        }
        try storage.database.writeWithoutTransaction { _ = try $0.checkpoint(.truncate) }
        try storage.database.close()
        return Seeded(directory: directory, now: now, month: month, start: start)
    }

    /// Meals, intakes, doses and activities in turn, as their writers store them.
    private static func draft(_ index: Int, time: Date) -> EventDraft {
        switch index % 4 {
        case 0:
            EventDraft(type: .meal, time: time, value: 47, detail: ["plate_g": .number(214), "tier": .string("measured")])
        case 1:
            EventDraft(type: .intake, time: time, value: 30, mark: "manual", detail: ["protein_g": .number(6)])
        case 2:
            EventDraft(
                type: .insulin, time: time, value: 6, kind: index % 8 == 2 ? "bolus" : "basal", mark: "manual",
                detail: ["product": .string("NovoRapid")]
            )
        default:
            EventDraft(type: .activity, time: time, value: 45, kind: "walk", mark: "manual")
        }
    }
}
