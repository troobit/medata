import Estimation
import Foundation
import GRDB
import Platform

/// The write behind `Record` (estimation 8.1, 8.3 to 8.5; estimation design, Recording a meal). It
/// spans modules: the meal's files go through `ArtefactStore`, and its event and rows through
/// `MealStore`, in one transaction with what `extras` adds.
public struct MealRecorder: Sendable {
    private let storage: Storage
    private let store: MealStore
    private let artefacts: ArtefactStore
    private let log: Log

    public init(storage: Storage, store: MealStore, artefacts: ArtefactStore, log: Log = Log(category: "Capture")) {
        self.storage = storage
        self.store = store
        self.artefacts = artefacts
        self.log = log
    }

    /// Writes every file of the meal under its identifier, the attempt's, then its event, its rows and
    /// `extras` in one transaction: training adds a weighed record through `extras` (training 13.4).
    /// A file that cannot be written is logged and the meal is recorded without it (8.4). No file is
    /// written once the transaction has begun, so none is added after it commits. A transaction that
    /// throws removes the files already written and rethrows, so nothing of the meal remains.
    public func recordMeal(_ draft: MealDraft, extras: @escaping @Sendable (Database) throws -> Void = { _ in }) async throws {
        let meal = draft.id
        for artefact in draft.artefacts {
            do {
                try artefacts.write(try artefact.data(), meal: meal, name: artefact.name)
            } catch {
                log.error("artefact.failed", .id(meal), .code(artefact.name))
            }
        }
        do {
            try await storage.database.write { [store] db in
                try store.insert(draft, event: meal, db)
                try extras(db)
            }
        } catch {
            do {
                try artefacts.deleteAll(meal: meal)
            } catch {
                log.error("meal_files_not_removed", .id(meal))
            }
            throw error
        }
    }
}
