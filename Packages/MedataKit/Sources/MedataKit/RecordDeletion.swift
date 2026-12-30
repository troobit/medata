import Foundation
import Glucose
import GRDB
import Platform
import Records
import Synchronization

/// Every deletion in the app, of one record or of all (records 10.7–10.11). No module has a
/// delete of its own.
public struct RecordDeletion: Sendable {
    /// `tmp/export/`, where the export archive is staged and kept while it is shared.
    public static let exportDirectory = FileManager.default.temporaryDirectory.appending(path: "export", directoryHint: .isDirectory)

    private let storage: Storage
    private let eventLog: EventLog
    private let artefacts: ArtefactStore
    private let developerMode: DeveloperMode
    private let exportDirectory: URL
    private let cleanUpRequests: @Sendable () -> Void
    private let dropOutboxSnapshot: @Sendable () async -> Void
    private let background = Background()
    private let log = Log(category: "records")

    /// `cleanUpRequests` has training remove what it kept of the requests that made the deleted
    /// records (voice 7.2). `dropOutboxSnapshot` has training's outbox remove its snapshot, so no copy made for a pull
    /// outlives a deleted record.
    public init(
        storage: Storage, log: EventLog, artefacts: ArtefactStore, developerMode: DeveloperMode,
        exportDirectory: URL = RecordDeletion.exportDirectory,
        cleanUpRequests: @escaping @Sendable () -> Void = {},
        dropOutboxSnapshot: @escaping @Sendable () async -> Void = {}
    ) {
        self.storage = storage
        eventLog = log
        self.artefacts = artefacts
        self.developerMode = developerMode
        self.exportDirectory = exportDirectory
        self.cleanUpRequests = cleanUpRequests
        self.dropOutboxSnapshot = dropOutboxSnapshot
    }

    /// Deletes the scope's records, with everything that belongs to them, in one transaction, and
    /// returns how many there were once it has committed. A throw leaves every table as it was
    /// (10.11). What is outside the database is then removed in the background.
    @discardableResult
    public func delete(_ scope: DeletionScope) async throws -> Int {
        let eventLog = eventLog
        let (count, meals) = try await storage.database.write { db in
            let meals = try eventLog.ids(of: .meal, in: scope, in: db)
            // What is deleted stays deleted when a glucose source gives it again (glucose 7.1).
            try GlucoseIngestor.noteDeletion(of: scope, log: eventLog, in: db)
            return (try eventLog.delete(scope, in: db), meals)
        }
        background.run { await removeCopies(meals: meals) }
        return count
    }

    /// Returns once the background work of every deletion so far has ended.
    func settled() async {
        await background.wait()
    }

    /// Removes what a committed deletion left outside the tables: the deleted content in the
    /// write-ahead log, each deleted meal's files, and the copies made for sharing or for a pull
    /// (10.8, 10.9). A file that cannot be removed is logged; `FileSweep` removes it at a launch.
    private func removeCopies(meals: [UUID]) async {
        await checkpoint()
        for meal in meals {
            do {
                try artefacts.deleteAll(meal: meal)
            } catch {
                log.error("meal_files_not_removed", .id(meal))
            }
            do {
                try await developerMode.deleteCollected(meal: meal)
            } catch {
                log.error("meal_collection_not_removed", .id(meal))
            }
        }
        cleanUpRequests()
        if FileManager.default.fileExists(atPath: exportDirectory.path) {
            do {
                try FileManager.default.removeItem(at: exportDirectory)
            } catch {
                log.error("export_not_removed")
            }
        }
        await dropOutboxSnapshot()
    }

    /// Empties the write-ahead log. It cannot while a reader still reads from the log, as a page
    /// does just after the deletion is announced, so it tries again for a few seconds.
    private func checkpoint() async {
        for _ in 0..<50 {
            do {
                try await storage.database.writeWithoutTransaction { db in
                    _ = try db.checkpoint(.truncate)
                }
                return
            } catch let error as DatabaseError where error.resultCode == .SQLITE_BUSY {
                try? await Task.sleep(for: .milliseconds(100))
            } catch {
                break
            }
        }
        log.error("checkpoint_failed")
    }
}

/// Removes the files of every meal that is no longer in the database (records 10.9). It covers a
/// removal that failed and an app that stopped between a deletion's commit and its removals.
public struct FileSweep: Sendable {
    private let storage: Storage
    private let eventLog: EventLog
    private let artefacts: ArtefactStore
    private let log = Log(category: "records")

    public init(storage: Storage, log: EventLog, artefacts: ArtefactStore) {
        self.storage = storage
        eventLog = log
        self.artefacts = artefacts
    }

    /// Called at every launch.
    public func run() async {
        let meals = artefacts.mealsWithFiles()
        guard !meals.isEmpty else { return }
        let eventLog = eventLog
        // A read that throws removes nothing; the next launch sweeps again.
        guard let gone = try? await storage.database.read({ db in
            try meals.filter { try eventLog.event($0, in: db) == nil }
        }) else { return }
        for meal in gone {
            do {
                try artefacts.deleteAll(meal: meal)
            } catch {
                log.error("meal_files_not_removed", .id(meal))
            }
        }
    }
}

/// Runs each piece of work after the one before it, off the caller's task.
private final class Background: Sendable {
    private let last = Mutex<Task<Void, Never>?>(nil)

    func run(_ work: @escaping @Sendable () async -> Void) {
        last.withLock { last in
            let previous = last
            last = Task.detached(priority: .utility) {
                await previous?.value
                await work()
            }
        }
    }

    func wait() async {
        await last.withLock { $0 }?.value
    }
}
