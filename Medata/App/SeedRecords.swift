#if DEBUG
import Foundation
import GRDB
import Records

/// A Debug build given `MEDATA_RECORDS` starts from an empty data directory of its own and stores
/// the records that JSON array names, so the UI tests can show records that cannot be typed by
/// hand, such as `cgm` readings and meals. Each entry has a `type` (an event type, or `cgm` or
/// `bgl` for a reading), `ago` in minutes before launch, and `value`, `kind`, `mark` and `detail`
/// as the tables hold them.
enum SeedRecords {
    private struct Entry: Decodable {
        let type: String
        let ago: Double
        let value: Double?
        let kind: String?
        let mark: String?
        let detail: Detail?
    }

    static var json: String? {
        ProcessInfo.processInfo.environment["MEDATA_RECORDS"]
    }

    /// `tmp/MedataSeeded/`, emptied at each launch that seeds.
    static func emptyDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "MedataSeeded", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: directory)
        return directory
    }

    static func store(_ json: String, in log: EventLog) throws {
        let entries = try JSONDecoder().decode([Entry].self, from: Data(json.utf8))
        let now = Date.now
        try log.storage.database.write { db in
            for entry in entries {
                let time = now - entry.ago * 60
                if entry.type == "cgm" || entry.type == "bgl" {
                    try log.insert([ReadingDraft(time: time, value: entry.value ?? 0, kind: entry.type, mark: entry.mark ?? "manual")], in: db)
                } else {
                    let draft = EventDraft(
                        type: EventType(rawValue: entry.type), time: time, value: entry.value, kind: entry.kind, mark: entry.mark,
                        detail: entry.detail ?? [:]
                    )
                    try log.insert(draft, in: db)
                }
            }
        }
    }
}
#endif
