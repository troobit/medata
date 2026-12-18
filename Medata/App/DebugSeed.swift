#if DEBUG
import Foundation
import Platform
import Records

/// Records a Debug build writes at launch when `MEDATA_SEED` names a set and nothing is stored,
/// so the UI tests have meals and `cgm` readings before the modules that write them exist.
enum DebugSeed {
    static func run(_ name: String, storage: Storage, log: EventLog) {
        let calendar = Calendar.medata(zone: .current)
        /// A local time on 25 August 2026.
        func at(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 8, day: 25, hour: hour, minute: minute)) ?? .distantPast
        }
        var events: [EventDraft] = []
        var readings: [ReadingDraft] = []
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
        default:
            return
        }
        try? storage.database.write { db in
            guard try log.latestListedTime(before: .distantFuture, streams: [.meal, .intake, .insulin, .bgl, .cgm, .activity], in: db) == nil else {
                return
            }
            try log.insert(events, in: db)
            try log.insert(readings, in: db)
        }
    }
}
#endif
