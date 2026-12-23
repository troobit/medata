import Dosing
import Estimation
import Foundation
import GRDB
import MedataKit
import Platform
import Records
import Training

/// What the meal review and meal detail work through. Made once, in `MedataApp.init`, and given
/// to the pages through the environment.
@Observable final class MealServices {
    let database: any DatabaseWriter
    let log: EventLog
    let store: MealStore
    let recorder: MealRecorder
    let artefacts: ArtefactStore
    let foods: FoodDatabase
    /// The same foods by name, as the sheets list them.
    let foodIndex: FoodIndex
    let deletion: RecordDeletion
    let presets: Presets
    /// What training adds to the write behind `Record` (training design, Recording a meal).
    let training: MealExtras
    private let dose: DoseContextLoader
    private let now: @Sendable () -> Date

    init(
        storage: Storage, log: EventLog, artefacts: ArtefactStore, foods: FoodDatabase, deletion: RecordDeletion, dose: DoseContextLoader,
        presets: Presets = Presets(), now: @escaping @Sendable () -> Date
    ) {
        database = storage.database
        self.log = log
        self.artefacts = artefacts
        self.foods = foods
        foodIndex = FoodIndex(foods.foods)
        self.deletion = deletion
        self.presets = presets
        self.dose = dose
        self.now = now
        let store = MealStore(storage: storage, log: log, artefacts: artefacts, foods: foods)
        self.store = store
        recorder = MealRecorder(storage: storage, meals: store, artefacts: artefacts)
        training = MealExtras(storage: storage)
    }

    /// The suggested dose of a meal: for the present on the review, and for the meal's own time on meal detail.
    func suggestedDose(_ reference: SuggestedDoseModel.Reference) -> SuggestedDoseModel {
        SuggestedDoseModel(database: database, loader: dose, reference: reference, now: now)
    }

    func event(_ meal: UUID) async -> Event? {
        let log = log
        return try? await database.read { try log.event(meal, in: $0) }
    }

    /// The meal's top-down photo, where its file is there (estimation 8.4).
    func photo(_ meal: UUID) -> Data? {
        artefacts.url(meal: meal, name: MealArtefacts.topPhoto).flatMap { try? Data(contentsOf: $0) }
    }
}
