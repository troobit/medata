#if DEBUG
import Foundation
import Platform
import Records

/// Records a Debug build writes at launch when `MEDATA_SEED` names a set and nothing is stored,
/// so the UI tests have meals and `cgm` readings before the modules that write them exist.
enum DebugSeed {
    static func run(_ name: String, storage: Storage, log: EventLog, now: Date) {
        let calendar = Calendar.medata(zone: .current)
        /// A local time on 25 August 2026.
        func at(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 8, day: 25, hour: hour, minute: minute)) ?? .distantPast
        }
        var events: [EventDraft] = []
        var readings: [ReadingDraft] = []
        /// How many of the readings, from the first, are marked disputed.
        var disputed = 0
        switch name {
        case "timeline":
            events = [
                EventDraft(type: .meal, time: at(14, 32), value: 47, detail: ["plate_g": .number(214), "foods": .array([.string("White rice, boiled"), .string("Chicken")])]),
                EventDraft(type: .intake, time: at(14, 0), value: 30, mark: "manual", detail: ["food": .string("Muffin"), "protein_g": .number(6), "fat_g": .number(13)]),
                EventDraft(type: .intake, time: at(13, 50), value: 17, mark: "quick add", detail: ["alcohol_std": .number(2.2)]),
                EventDraft(type: .insulin, time: at(13, 40), value: 12, kind: "bolus", mark: "manual"),
                EventDraft(type: .activity, time: at(10, 50), value: 45, kind: "walk", mark: "manual"),
                EventDraft(type: .insulin, time: at(10, 30), value: 20, kind: "basal", mark: "manual"),
            ]
            readings = (0...30).map { ReadingDraft(time: at(11, 10 + $0), value: 5.0 + Double($0) / 10, kind: "cgm", mark: "sensor") } + [
                ReadingDraft(time: at(11, 0), value: 6.2, kind: "bgl", mark: "manual"),
                ReadingDraft(time: at(10, 40), value: 5.5, kind: "cgm", mark: "sensor"),
                ReadingDraft(time: at(10, 20), value: 7.1, kind: "bgl", mark: "meter"),
            ]
        case "long":
            // `1 g` is the newest and `60 g` the oldest, ten minutes apart.
            events = (1...60).map { EventDraft(type: .intake, time: at(23, 0) - Double($0) * 600, value: Double($0), mark: "manual") }
        case "dates":
            // One record today, two on the 16th of last month and one on its 14th, for `Delete by Date…`.
            let today = calendar.startOfDay(for: .now)
            let month = calendar.date(byAdding: .month, value: -1, to: calendar.dateInterval(of: .month, for: today)?.start ?? today) ?? today
            events = [(today, 1.0), (month + 15 * 86_400 + 43_200, 2), (month + 13 * 86_400 + 43_200, 4)].map {
                EventDraft(type: .intake, time: $0.0, value: $0.1, mark: "manual")
            }
            readings = [ReadingDraft(time: month + 15 * 86_400 + 43_200, value: 6.2, kind: "bgl", mark: "meter")]
        case "graph":
            // Today's records, for the Graph: a meal, an intake, a dose, an activity and glucose.
            let today = calendar.startOfDay(for: .now)
            events = [
                EventDraft(type: .meal, time: today + 600, value: 47, detail: ["plate_g": .number(214)]),
                EventDraft(type: .insulin, time: today + 420, value: 12, kind: "bolus", mark: "manual"),
                EventDraft(type: .intake, time: today + 300, value: 30, mark: "manual"),
                EventDraft(type: .activity, time: today + 3000, value: 45, kind: "walk", mark: "manual"),
            ]
            readings = (0..<20).map { ReadingDraft(time: today + Double($0) * 60, value: 5.0 + Double($0) / 10, kind: "cgm", mark: "sensor") } + [
                ReadingDraft(time: today + 180, value: 6.2, kind: "bgl", mark: "manual"),
            ]
        case "graphday":
            // A whole day for the Graph: a reading every five minutes, a basal dose and two boluses that overlap.
            let today = calendar.startOfDay(for: .now)
            events = [
                EventDraft(type: .insulin, time: today + 7 * 3600, value: 20, kind: "basal", mark: "manual"),
                EventDraft(type: .insulin, time: today + 8 * 3600, value: 12, kind: "bolus", mark: "manual"),
                EventDraft(type: .intake, time: today + 8.25 * 3600, value: 60, mark: "manual"),
                EventDraft(type: .insulin, time: today + 11 * 3600, value: 8, kind: "bolus", mark: "manual"),
                EventDraft(type: .intake, time: today + 11.25 * 3600, value: 40, mark: "manual"),
            ]
            readings = (0..<288).map { index in
                let value = 7 + 2.5 * sin(Double(index) / 24)
                return ReadingDraft(time: today + Double(index) * 300, value: (value * 10).rounded() / 10, kind: "cgm", mark: "sensor")
            }
        case "home":
            // A rising `cgm` run that ends at 4.0 five seconds ago, and three older single
            // readings: one below, one above and one within the range the settings start with. The
            // intake was eaten for the low, so Home has no line for it.
            events = [EventDraft(type: .intake, time: now - 3000, value: 20, mark: "manual")]
            readings = (0...20).map { ReadingDraft(time: now - Double(20 - $0) * 60 - 5, value: Double(20 + $0) / 10, kind: "cgm", mark: "sensor") } + [
                ReadingDraft(time: now - 3600, value: 3.2, kind: "bgl", mark: "manual"),
                ReadingDraft(time: now - 5400, value: 12.0, kind: "cgm", mark: "sensor"),
                ReadingDraft(time: now - 7200, value: 6.0, kind: "bgl", mark: "manual"),
            ]
        case "dose":
            // Two intakes with no bolus beside them, inside the six hours a suggested dose looks back.
            events = [(4.0, 20.0), (2, 60)].map { hours, grams in
                EventDraft(type: .intake, time: now - hours * 3600, value: grams, mark: "manual")
            }
        case "insulin":
            // The last dose of each kind, too long ago to be still acting, and a high reading.
            events = [(8.0, 7.0, "bolus"), (22, 20, "basal")].map { hours, units, kind in
                EventDraft(type: .insulin, time: now - hours * 3600, value: units, kind: kind, mark: "manual")
            }
            readings = [ReadingDraft(time: now - 300, value: 12.4, kind: "bgl", mark: "manual")]
        case "low":
            // Lows at 02:00 and from 04:10 to 04:20 with nothing eaten for either, and the last basal dose.
            events = [EventDraft(type: .insulin, time: now - 16.5 * 3600, value: 20, kind: "basal", mark: "manual")]
            readings = [(2, 0, 3.3), (4, 10, 3.4), (4, 15, 3.1), (4, 20, 3.6)].map {
                ReadingDraft(time: at($0.0, $0.1), value: $0.2, kind: "cgm", mark: "sensor")
            }
        case "disputed":
            // Three `cgm` readings, the first two marked disputed (glucose 2.3).
            readings = (0..<3).map { ReadingDraft(time: .now - Double($0 + 1) * 600, value: 6.0, kind: "cgm", mark: "sensor") }
            disputed = 2
        default:
            return
        }
        try? storage.database.write { db in
            guard try log.latestListedTime(before: .distantFuture, streams: [.meal, .intake, .insulin, .bgl, .cgm, .activity], in: db) == nil else {
                return
            }
            try log.insert(events, in: db)
            for reading in try log.insert(readings, in: db).prefix(disputed) {
                try db.execute(sql: "INSERT INTO glucose_reading (reading_seq, disputed) VALUES (?, 1)", arguments: [reading.seq])
            }
        }
    }

    /// Makes every deletion of a record throw, for the UI test of a failed delete (records 10.11).
    /// The trigger lives on the writer's connection and is in no file.
    static func refuseDeletes(_ storage: Storage) {
        try? storage.database.writeWithoutTransaction { db in
            for table in ["event", "reading"] {
                try db.execute(sql: "CREATE TEMP TRIGGER refuse_\(table) BEFORE DELETE ON \(table) BEGIN SELECT RAISE(ABORT, 'refused'); END")
            }
        }
    }

    /// Makes every insert into the named tables fail, so the UI tests can meet a meal or a
    /// correction that cannot be written (`MEDATA_REFUSE_INSERTS`, a comma-separated list).
    static func refuseInserts(_ storage: Storage, into tables: [String]) {
        try? storage.database.writeWithoutTransaction { db in
            for table in tables {
                try db.execute(sql: "CREATE TEMP TRIGGER refuse_insert_\(table) BEFORE INSERT ON \(table) BEGIN SELECT RAISE(ABORT, 'refused'); END")
            }
        }
    }
}
#endif
