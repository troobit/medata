import Foundation
import GRDB
import Platform

/// What training adds to the one write behind `Record`: the weights entered on the review and the
/// attempt's row of the estimation log (training design, Recording a meal).
public struct MealExtras: Sendable {
    private let entries: EstimationLogStore
    private let weighed: WeighedStore
    private let log: Log

    public init(storage: Storage, log: Log = Log(category: "training")) {
        entries = EstimationLogStore(storage: storage)
        weighed = WeighedStore(storage: storage)
        self.log = log
    }

    /// The closure for `recordMeal`'s `extras`. The attempt's log row is tied to the meal where
    /// there is one, and otherwise made from `entry`, so it is there whichever of this write and
    /// the recorder's task runs first; `entry` is nothing while developer mode is off.
    ///
    /// Weights that cannot be saved throw, so nothing of the meal is stored and the review keeps
    /// them. A log row that cannot be written is logged, and the meal is recorded without it (9.6).
    public func writing(attempt: UUID, entry: EstimationLogEntry?, weighed record: WeighedRecord?) -> @Sendable (Database) throws -> Void {
        { [entries, weighed, log] db in
            if let record { try weighed.save(record, in: db) }
            do {
                try db.inSavepoint {
                    if try !entries.setMeal(attempt: attempt, in: db), let entry { try entries.insert(entry, in: db) }
                    return .commit
                }
            } catch {
                log.error("log_entry.failed", .id(attempt))
            }
        }
    }
}
