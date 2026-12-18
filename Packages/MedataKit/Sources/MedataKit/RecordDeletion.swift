import Foundation
import GRDB
import Platform
import Records

public extension URL {
    /// `tmp/export/`, where the export archive is staged and kept while it is shared (records
    /// design, Export).
    static var exportDirectory: URL {
        FileManager.default.temporaryDirectory.appending(path: "export", directoryHint: .isDirectory)
    }
}

/// Every deletion in the app, of one record or of all; no module has a delete of its own (records
/// 10.7–10.11; records design, Deletion).
public struct RecordDeletion: Sendable {
    private let log: EventLog
    private let artefacts: ArtefactStore
    private let developerMode: DeveloperMode
    private let exportDirectory: URL
    private let dropOutboxSnapshot: @Sendable () async -> Void
    private let logger = Log(category: "records")

    /// `dropOutboxSnapshot` is how training's outbox drops the copy it keeps for sharing, so that
    /// no copy outlives a deleted record.
    public init(
        log: EventLog, artefacts: ArtefactStore, developerMode: DeveloperMode, exportDirectory: URL = .exportDirectory,
        dropOutboxSnapshot: @escaping @Sendable () async -> Void = {}
    ) {
        self.log = log
        self.artefacts = artefacts
        self.developerMode = developerMode
        self.exportDirectory = exportDirectory
        self.dropOutboxSnapshot = dropOutboxSnapshot
    }

    /// Deletes the scope's records, with everything that belongs to them, in one transaction and
    /// returns how many records it deleted; a throw deletes nothing (1.5, 10.8, 10.11). Returns
    /// once the transaction has committed. The files and copies are removed after it in the
    /// background.
    @discardableResult
    public func delete(_ scope: DeletionScope) async throws -> Int {
        try await commit(scope).count
    }

    /// `delete`, also giving the background removal so that a test can wait for it.
    func commit(_ scope: DeletionScope) async throws -> (count: Int, cleanUp: Task<Void, Never>) {
        let log = log
        let (count, meals) = try await log.storage.database.write { db in
            let meals = try log.ids(of: .meal, in: scope, in: db)
            return (try log.delete(scope, in: db), meals)
        }
        // Not structured: the removal outlives the call, which returns at the commit (10.12).
        let cleanUp = Task { await removeCopies(meals: meals) }
        return (count, cleanUp)
    }

    /// Empties the write-ahead log, removes the deleted meals' files and what developer mode
    /// collected about them, removes `tmp/export/`, and has the outbox drop its snapshot. A file
    /// that cannot be removed is logged and left to `FileSweep` (10.9).
    private func removeCopies(meals: [UUID]) async {
        do {
            // Freed pages are overwritten (secure delete); this takes the old pages out of the log.
            try await log.storage.database.writeWithoutTransaction { _ = try $0.checkpoint(.truncate) }
        } catch {
            logger.error("deletion_checkpoint_failed")
        }
        for meal in meals {
            do {
                try artefacts.deleteAll(meal: meal)
            } catch {
                logger.error("meal_files_not_removed", .id(meal))
            }
            do {
                try await developerMode.deleteCollected(meal: meal)
            } catch {
                logger.error("collected_not_removed", .id(meal))
            }
        }
        if FileManager.default.fileExists(atPath: exportDirectory.path) {
            do {
                try FileManager.default.removeItem(at: exportDirectory)
            } catch {
                logger.error("export_folder_not_removed")
            }
        }
        await dropOutboxSnapshot()
    }
}

/// Removes the files of every meal that is no longer in the database: those a deletion could not
/// remove, or did not reach because the app stopped after the commit (records 10.9). Run at every
/// launch, before a meal can be captured, since a meal's files are written before its event.
public struct FileSweep: Sendable {
    private let log: EventLog
    private let artefacts: ArtefactStore
    private let logger = Log(category: "records")

    public init(log: EventLog, artefacts: ArtefactStore) {
        self.log = log
        self.artefacts = artefacts
    }

    public func run() async {
        let meals = artefacts.mealsWithFiles()
        guard !meals.isEmpty else { return }
        let log = log
        let stored: Set<UUID>
        do {
            stored = try await log.storage.database.read { db in
                try Set(meals.filter { try log.event($0, in: db) != nil })
            }
        } catch {
            logger.error("file_sweep_read_failed")
            return
        }
        for meal in meals where !stored.contains(meal) {
            do {
                try artefacts.deleteAll(meal: meal)
            } catch {
                logger.error("meal_files_not_removed", .id(meal))
            }
        }
    }
}
