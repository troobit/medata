import Estimation
import Foundation

/// What the developer weighed of one meal: the foods that were on the plate, with grams from a
/// kitchen scale for those that were weighed (training 13.2, 13.4). It is the only truth any
/// accuracy figure is worked out from (1.1).
public struct WeighedRecord: Sendable, Codable, Equatable {
    public struct Food: Sendable, Codable, Equatable {
        /// The food-list key, or the shown name of a food the database does not have.
        public var food: String
        /// Whole grams; nothing for a food that was not weighed.
        public var grams: Int?
        /// By the database of the edition the record names. Never worked out again from another.
        public var carbohydrate: Double?

        public init(food: String, grams: Int?, carbohydrate: Double?) {
            self.food = food
            self.grams = grams
            self.carbohydrate = carbohydrate
        }
    }

    /// The meal's identity, which is its attempt's.
    public var meal: UUID
    /// Kept to the millisecond.
    public var enteredAt: Date
    public var databaseEdition: String
    public var foods: [Food]

    public init(meal: UUID, enteredAt: Date, databaseEdition: String, foods: [Food]) {
        self.meal = meal
        self.enteredAt = enteredAt
        self.databaseEdition = databaseEdition
        self.foods = foods
    }

    /// The listed foods with the grams typed for each, their carbohydrate worked out from `database`.
    public init(meal: UUID, enteredAt: Date, weights: [(food: String, grams: Int?)], database: FoodDatabase) {
        self.init(
            meal: meal, enteredAt: enteredAt, databaseEdition: database.edition,
            foods: weights.map { food, grams in
                Food(food: food, grams: grams, carbohydrate: database.food(food).flatMap { food in grams.map { Double($0) * food.carbohydrate.value / 100 } })
            }
        )
    }

    /// Every listed food was weighed. A record that is not is truth only for the foods that were.
    public var isComplete: Bool {
        !foods.isEmpty && foods.allSatisfy { $0.grams != nil }
    }

    /// The weighed carbohydrate of the meal. Nothing for a partial record, and nothing where a
    /// weighed food's carbohydrate is not known.
    public var carbohydrate: Double? {
        let known = foods.compactMap(\.carbohydrate)
        return isComplete && known.count == foods.count ? known.reduce(0, +) : nil
    }
}
