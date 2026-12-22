import Dosing
import Estimation
import Foundation
import GRDB
import MedataKit
import Platform
import Records

/// What the meal review and meal detail read and write through (estimation design, Meal review
/// and meal detail; Recording a meal). The app makes one when its database is open and the food
/// database has passed its load checks.
struct MealServices {
    let store: MealStore
    let recorder: MealRecorder
    let artefacts: ArtefactStore
    let deletion: RecordDeletion
    let presets: Presets
    /// What a suggested dose reads, and from where.
    let database: any DatabaseReader
    let dose: DoseContextLoader
    let observers: AttemptObservers
    var now: @Sendable () -> Date = { .now }

    var foodDatabase: FoodDatabase {
        store.foodDatabase
    }

    /// The write behind `Record` (8.1). A Debug build given `MEDATA_DROP_FILES` removes the named files
    /// of the meal once it is written, as if they could not be written (8.4).
    func record(_ draft: MealDraft) async throws {
        try await recorder.recordMeal(draft)
        #if DEBUG
        for name in ProcessInfo.processInfo.environment["MEDATA_DROP_FILES"]?.split(separator: ",") ?? [] {
            if let url = artefacts.url(meal: draft.id, name: String(name)) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        #endif
    }

    /// The suggested dose of a meal: for the present on the review, and for the meal's own time on
    /// meal detail (dosing 6.1).
    func suggestedDose(_ reference: SuggestedDoseModel.Reference) -> SuggestedDoseModel {
        SuggestedDoseModel(database: database, loader: dose, reference: reference, now: now)
    }

    /// A correction the user makes now (10.1).
    func correction(_ change: Change) -> Correction {
        Correction(id: UUID(), at: now(), author: .user, change: change)
    }
}
