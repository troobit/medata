#if DEBUG
import Dosing
import Foundation
import GRDB
import Platform
import Records

/// Records a Debug build writes at launch when `MEDATA_SEED` names a set and nothing is stored,
/// so the UI tests have meals and `cgm` readings before the modules that write them exist.
enum DebugSeed {
    static func run(_ name: String, storage: Storage, log: EventLog, now: Date = .now) {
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
                EventDraft(type: .meal, time: at(14, 32), value: 47, detail: ["plate_g": .number(214)]),
                EventDraft(type: .intake, time: at(14, 0), value: 30, mark: "manual"),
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
        case "home":
            // A rising `cgm` run that ends at 4.0 five seconds ago, and three older single
            // readings: one below, one above and one within the range the settings start with.
            let now = Date.now
            readings = (0...20).map { ReadingDraft(time: now - Double(20 - $0) * 60 - 5, value: Double(20 + $0) / 10, kind: "cgm", mark: "sensor") } + [
                ReadingDraft(time: now - 3600, value: 3.2, kind: "bgl", mark: "manual"),
                ReadingDraft(time: now - 5400, value: 12.0, kind: "cgm", mark: "sensor"),
                ReadingDraft(time: now - 7200, value: 6.0, kind: "bgl", mark: "manual"),
            ]
        case "dose":
            // An intake an hour ago with no bolus recorded for it (dosing 7.11).
            events = [EventDraft(type: .intake, time: now - 3600, value: 30, mark: "manual")]
        case "missed":
            // The same, with a `cgm` reading of 6.2 five minutes ago, so a correction has every input.
            events = [EventDraft(type: .intake, time: now - 3600, value: 30, mark: "manual")]
            readings = [ReadingDraft(time: now - 300, value: 6.2, kind: "cgm", mark: "sensor")]
        case "high", "level":
            // One `cgm` reading five minutes ago: 12.4, or 6.2, which corrects to 0 U at a target of 6.0.
            readings = [ReadingDraft(time: now - 300, value: name == "high" ? 12.4 : 6.2, kind: "cgm", mark: "sensor")]
        case "doses":
            // A bolus eight hours ago and a basal dose twenty hours ago, each the last of its kind.
            events = [
                EventDraft(type: .insulin, time: now - 8 * 3600, value: 7, kind: "bolus", mark: "manual"),
                EventDraft(type: .insulin, time: now - 20 * 3600, value: 14, kind: "basal", mark: "manual"),
            ]
        case "lows":
            // Two `cgm` readings below the range at 04:10 and 04:15 on 25 August 2026, with no
            // carbohydrate recorded (dosing 15.2), and a basal dose 16 hours before now.
            readings = [(10, 3.1), (15, 3.3)].map { ReadingDraft(time: at(4, $0.0), value: $0.1, kind: "cgm", mark: "sensor") }
            events = [EventDraft(type: .insulin, time: now - 16 * 3600, value: 14, kind: "basal", mark: "manual")]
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

    /// Stores the insulin settings `MEDATA_INSULIN_SETTINGS` gives as JSON, so a UI test's
    /// suggested dose does not depend on the time of day it runs at.
    static func storeInsulinSettingsIfAsked() {
        guard let json = ProcessInfo.processInfo.environment["MEDATA_INSULIN_SETTINGS"],
              (try? JSONDecoder().decode(InsulinSettings.self, from: Data(json.utf8))) != nil else { return }
        UserDefaults.standard.set(json, forKey: InsulinSettingsStore.key)
    }

    /// Stores the scheduled doses `MEDATA_SCHEDULES` gives as JSON, before the store is made.
    static func storeSchedulesIfAsked() {
        guard let json = ProcessInfo.processInfo.environment["MEDATA_SCHEDULES"] else { return }
        UserDefaults.standard.set(json, forKey: ScheduledDoseStore.key)
    }

    /// With `MEDATA_ADJUST`, the next open of the insulin mode is as `Adjust` on the first
    /// outstanding occurrence makes it (dosing 11.6), until Home's card exists to do so.
    static func adjustIfAsked(_ schedules: ScheduledDoseStore, storage: Storage, prefill: EntryPrefill, now: Date) {
        guard ProcessInfo.processInfo.environment["MEDATA_ADJUST"] != nil,
              let occurrence = try? storage.database.read({ try schedules.outstanding(at: now, in: $0) }).first else { return }
        prefill.insulin = .adjust(occurrence)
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
}
#endif
