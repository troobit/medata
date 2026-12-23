import Estimation
import Foundation
import Records
import Training

/// What the weighed-mass sheet holds, apart from its view (training section 13): the foods that were
/// on the plate, with the grams from the scale for those that were weighed.
@Observable
final class WeighedMassModel {
    struct WeighedFood: Identifiable, Equatable {
        let id = UUID()
        /// Its key in the database, or the shown name of a food the database does not have.
        let food: String
        let name: String
        /// Whole grams from 1 to 5,000, or none: a `0` is not taken (13.1).
        var grams: NumberEntry {
            didSet {
                if grams.scaled == 0 { grams.delete() }
            }
        }

        init(food: String, grams: Int?, database: FoodDatabase) {
            self.food = food
            name = database.food(food)?.name ?? food
            self.grams = NumberEntry(decimals: 0, maximum: 5000, prefilled: grams)
        }
    }

    var foods: [WeighedFood]
    private let opened: [WeighedFood]
    private let meal: UUID
    private let database: FoodDatabase

    /// Filled with the meal's record (13.5), or with its displayed foods where it has none (13.1).
    init(meal: UUID, editor: MealEditor, saved: WeighedRecord?, database: FoodDatabase) {
        self.meal = meal
        self.database = database
        opened = if let saved {
            saved.foods.map { WeighedFood(food: $0.food, grams: $0.grams, database: database) }
        } else {
            editor.state.rows.filter { !$0.removed }.map { WeighedFood(food: Self.food(of: $0, in: editor), grams: nil, database: database) }
        }
        foods = opened
    }

    /// The food a row is weighed as: its own in the database, which for a food a remote model named is
    /// the closest one, or the shown name of a food the user said the database does not have (Q65).
    private static func food(of row: MealState.Row, in editor: MealEditor) -> String {
        let named = editor.corrections.contains { correction in
            if case .food(row.number, .named(row.name), _) = correction.change { true } else { false }
        }
        return named ? row.name : row.food ?? row.name
    }

    /// One food has a mass; the others may be left without one (13.3).
    var canSave: Bool { foods.contains { $0.grams.scaled != nil } }

    /// A change that is not saved.
    var holdsWork: Bool { foods != opened }

    func add(_ food: Food) {
        foods.append(WeighedFood(food: food.id, grams: nil, database: database))
    }

    func remove(_ food: WeighedFood) {
        foods.removeAll { $0.id == food.id }
    }

    func record(at time: Date) -> WeighedRecord {
        WeighedRecord(meal: meal, enteredAt: time, weights: foods.map { ($0.food, $0.grams.scaled) }, database: database)
    }
}
