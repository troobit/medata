import Foundation
import GRDB
@testable import MedataKit
import Platform
import Records
@testable import Dosing

/// A `Storage` with the app's schema in a temporary directory and the kind of `EventLog` the app
/// makes, removed when the test ends.
final class DosingDatabase {
    let directory = FileManager.default.temporaryDirectory.appending(path: "DosingTests-\(UUID())")
    let storage: Storage
    let log: EventLog

    /// `zone` is the device's at each write.
    init(zone: TimeZone = .current) throws {
        storage = try Storage(directory: directory, schema: Schema.all)
        log = EventLog(storage: storage) { zone }
    }

    deinit {
        try? storage.database.close()
        try? FileManager.default.removeItem(at: directory)
    }

    /// The synchronous forms, which an asynchronous test can call with a closure that is not sendable.
    @discardableResult
    func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    @discardableResult
    func insert(_ type: EventType, at time: Date, value: Double? = nil, kind: String? = nil) throws -> Event {
        try write { try log.insert(EventDraft(type: type, time: time, value: value, kind: kind), in: $0) }
    }

    @discardableResult
    func insertReading(at time: Date, value: Double = 6.2) throws -> Reading {
        try write { try log.insert([ReadingDraft(time: time, value: value, kind: "cgm", mark: "sensor")], in: $0)[0] }
    }

    /// The rows of a table, as text, in the order of its key.
    func rows(_ table: String) throws -> [String] {
        try read { db in try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY 1, 2").map { "\($0)" } }
    }

    /// Deletes through the app's one deletion.
    @MainActor
    func delete(_ scope: DeletionScope) async throws {
        let deletion = RecordDeletion(
            storage: storage, log: log, artefacts: ArtefactStore(directory: directory),
            developerMode: DeveloperMode(defaults: UserDefaults(suiteName: directory.lastPathComponent) ?? .standard),
            exportDirectory: directory.appending(path: "export", directoryHint: .isDirectory)
        )
        try await deletion.delete(scope)
        // The export folder is removed in the background.
        await deletion.settled()
    }
}

/// 2027-01-15 08:00:00 UTC, a whole minute. Offsets of whole seconds from it are exact.
let base = Date(timeIntervalSince1970: 1_800_000_000)
