import Foundation
import GRDB
import Platform
@testable import Records

/// A `Storage` holding the Records schema in a temporary directory, removed when the test ends.
final class RecordsDatabase {
    static let zone = TimeZone(identifier: "Asia/Kolkata")!   // no clock changes: always 330 minutes east

    let directory = FileManager.default.temporaryDirectory.appending(path: "RecordsTests-\(UUID())")
    private(set) var storage: Storage
    let log: EventLog
    private let schema: [@Sendable (Database) throws -> Void]

    /// `extra` creates the tables a test gives another module, after the Records schema.
    init(extra: [@Sendable (Database) throws -> Void] = []) throws {
        schema = [EventLog.schema] + extra
        let storage = try Storage(directory: directory, schema: schema)
        self.storage = storage
        log = EventLog(storage: storage, zone: { Self.zone })
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    var database: DatabasePool { storage.database }

    /// Closes the database and opens it again, as a relaunch would.
    func reopen() throws {
        try storage.database.close()
        storage = try Storage(directory: directory, schema: schema)
    }

    /// The synchronous write, which an asynchronous test can call with a closure that is not sendable.
    @discardableResult
    func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try database.write(updates)
    }

    func read<T>(_ value: (Database) throws -> T) throws -> T {
        try database.read(value)
    }

    @discardableResult
    func insert(_ draft: EventDraft) throws -> Event {
        try database.write { try log.insert(draft, in: $0) }
    }

    @discardableResult
    func insert(_ drafts: [ReadingDraft]) throws -> [Reading] {
        try database.write { try log.insert(drafts, in: $0) }
    }
}

/// 2027-01-15 08:00:00 UTC, a whole second. Offsets of whole seconds from it are exact; a time
/// with a fraction is written `ms(_:)`, since `base + 0.123` need not be the `Date` the log reads back.
let base = Date(milliseconds: 1_800_000_000_000)

/// The instant `count` milliseconds after `base`.
func ms(_ count: Int64) -> Date {
    Date(milliseconds: 1_800_000_000_000 + count)
}

func draft(
    _ type: EventType, at time: Date = base, value: Double? = nil, kind: String? = nil, mark: String? = nil,
    detail: Detail = [:]
) -> EventDraft {
    EventDraft(type: type, time: time, value: value, kind: kind, mark: mark, detail: detail)
}

func reading(_ kind: String = "cgm", at time: Date = base, value: Double = 6.2, mark: String = "sensor") -> ReadingDraft {
    ReadingDraft(time: time, value: value, kind: kind, mark: mark)
}
