import Estimation
import Foundation
import GRDB
import Platform
import Records

/// The write behind `Record` (estimation 8.1 to 8.5; estimation design, Recording a meal). It
/// spans Records, Estimation and the meal's files, so it lives here. Before it is called nothing
/// about an estimate is on disk.
public struct MealRecorder: Sendable {
    private let storage: Storage
    private let meals: MealStore
    private let artefacts: ArtefactStore
    private let log: Log

    public init(storage: Storage, meals: MealStore, artefacts: ArtefactStore, log: Log = Log(category: "Capture")) {
        self.storage = storage
        self.meals = meals
        self.artefacts = artefacts
        self.log = log
    }

    /// Records the draft as one meal, whose identifier is the attempt's, and returns it.
    ///
    /// Every file is written first, and none after the transaction: a file that cannot be written
    /// is logged and the meal is recorded without it (8.4). The meal event, the estimate, the
    /// corrections, the remote record and whatever `extras` writes are then one transaction. If
    /// it throws, the files already written are removed and the error is thrown on.
    @discardableResult
    public func recordMeal(_ draft: MealDraft, extras: @escaping @Sendable (Database) throws -> Void = { _ in }) async throws -> UUID {
        let meal = draft.input.attempt
        for (name, data) in draft.artefacts {
            do {
                try artefacts.write(try data(), meal: meal, name: name)
            } catch {
                log.error("artefact.failed", .id(meal), .code(name))
            }
        }
        do {
            try await storage.database.write { [meals] db in
                try meals.insert(draft, event: meal, db)
                try extras(db)
            }
        } catch {
            do {
                try artefacts.deleteAll(meal: meal)
            } catch {
                // `FileSweep` removes them at a launch: no event holds this identifier.
                log.error("meal_files_not_removed", .id(meal))
            }
            throw error
        }
        return meal
    }
}
