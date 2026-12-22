import Foundation
import GRDB
import Platform
import Records

/// A recorded meal in the database: its event, the meal as estimated, its corrections and its remote
/// request's record (8.1, 8.2, 10.1, 12.9). The estimate is written once; corrections are added one
/// by one. A meal is deleted only through `RecordDeletion`, by its event, which every table cascades
/// from (8.8).
///
/// Each write also sets the meal's row summary on its event, so the Records row, the Graph and dosing
/// read the displayed figures without folding corrections (8.7, 11.5): the displayed carbohydrate
/// total as `value`, and as `detail` keys the plate mass (`plate_g`), the names of the foods not
/// removed in row order (`foods`), `corrected`, the model tag (`tag`) and the tier (`tier`). A key
/// with no value is absent; keys other modules write are left as they are.
public struct MealStore: Sendable {
    let storage: Storage
    let eventLog: EventLog
    /// What corrections are folded with for the summary (`MealState`).
    public let foodDatabase: FoodDatabase
    private let log = Log(category: "meal")

    public init(storage: Storage, log: EventLog, foodDatabase: FoodDatabase) {
        self.storage = storage
        eventLog = log
        self.foodDatabase = foodDatabase
    }

    /// Writes the meal's event, at the top-down photo's time with the summary, and every row of the
    /// meal, on the caller's transaction (8.1).
    public func insert(_ draft: MealDraft, event: UUID, _ db: Database) throws {
        let state = MealState(estimate: draft.estimate, corrections: draft.corrections, database: foodDatabase)
        var summary = EventDraft(id: event, type: .meal, time: draft.input.top.takenAt)
        summary.value = Self.summarise(state, into: &summary.detail)
        try eventLog.insert(summary, in: db)
        try MealRows.insert(draft.estimate, event: event, db)
        for (sequence, correction) in draft.corrections.enumerated() {
            try MealRows.insert(correction, sequence: sequence, event: event, db)
        }
        if let remote = draft.remote {
            try MealRows.insert(remote, event: event, db)
        }
    }

    /// Adds a correction made in meal detail and sets the new summary, in one transaction (10.1, 11.2).
    /// Throws `MealStoreError.notFound` for a meal that is not stored; a throw writes nothing.
    public func append(_ correction: Correction, to meal: UUID) async throws {
        try await storage.database.write { db in
            guard var recorded = try MealRows.meal(meal, db), var event = try eventLog.event(meal, in: db) else {
                throw MealStoreError.notFound
            }
            try MealRows.insert(correction, sequence: recorded.corrections.count, event: meal, db)
            recorded.corrections.append(correction)
            let state = MealState(estimate: recorded.estimate, corrections: recorded.corrections, database: foodDatabase)
            event.value = Self.summarise(state, into: &event.detail)
            try eventLog.update(event, in: db)
        }
    }

    /// The meal, or nil when it is not stored.
    public func meal(_ id: UUID) async throws -> RecordedMeal? {
        try await storage.database.read { try MealRows.meal(id, $0) }
    }

    /// The meal now and after every change to it, until the stream is dropped; nil while it is not
    /// stored (11.3). A read that fails is logged and ends the stream.
    public func observe(_ id: UUID) -> AsyncStream<RecordedMeal?> {
        let observation = ValueObservation.tracking { try MealRows.meal(id, $0) }.removeDuplicates()
        let (database, log) = (storage.database, log)
        return AsyncStream { continuation in
            let task = Task {
                do {
                    for try await meal in observation.values(in: database) {
                        continuation.yield(meal)
                    }
                } catch is CancellationError {
                } catch {
                    log.error("meal.observe_failed", .id(id))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Sets estimation's keys of the summary from the state and gives the event's value.
    private static func summarise(_ state: MealState, into detail: inout Detail) -> Double? {
        let totals = state.totals
        detail["plate_g"] = totals.mass.map(Detail.Value.number)
        detail["foods"] = .array(state.rows.filter { !$0.removed }.map { .string($0.current.name) })
        detail["corrected"] = .bool(state.corrected)
        detail["tag"] = state.modelTag.map(Detail.Value.string)
        detail["tier"] = state.estimate.tier.map { .string($0.rawValue) }
        return totals.carbohydrate
    }
}
