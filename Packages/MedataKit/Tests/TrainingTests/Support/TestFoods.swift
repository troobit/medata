import Foundation
import Platform
@testable import Estimation
@testable import Training

/// A food database of five list foods, with whole numbers a figure can be worked from by hand.
enum TestFoods {
    static func food(_ id: String, _ name: String, _ kind: FoodKind = .solid, density: Double = 1, carbohydrate: Double) -> Food {
        func sourced(_ value: Double) -> Sourced<Double> { Sourced(value: value, source: "test", conversion: nil) }
        return Food(
            id: id, name: name, kind: kind, density: sourced(density), energy: sourced(500), carbohydrate: sourced(carbohydrate),
            protein: sourced(3), fat: sourced(1), fibre: sourced(0.5), serving: nil, usual: nil,
            calibration: ["depth": CalibrationFactor(factor: 1.5, status: .calibrated, deviceVerified: true)]
        )
    }

    static let database = FoodDatabase(
        edition: "edition-7", foodListVersion: FoodList.version, sources: [], calibration: nil, licence: [],
        foods: [
            food("white_rice", "White rice", density: 0.8, carbohydrate: 30), food("chicken", "Chicken", carbohydrate: 0),
            food("milk", "Milk", .liquid, carbohydrate: 5), food("peas", "Peas", density: 0.5, carbohydrate: 10),
            food("chips", "Chips", density: 0.5, carbohydrate: 40),
        ]
    )

    /// An identity on the side given; the first byte of its hash decides (training 7.6).
    static func attempt(on side: CalibrationSplit) -> UUID {
        while true {
            let id = UUID()
            if CalibrationSplit.side(attempt: id) == side { return id }
        }
    }

    /// A complete weighed record whose carbohydrate is `truth`: grams of rice at 30 g per 100 g.
    static func weighed(_ meal: UUID = UUID(), carbohydrate truth: Double) -> WeighedRecord {
        WeighedRecord(
            meal: meal, enteredAt: Date(timeIntervalSince1970: 1_800_000_100), databaseEdition: "edition-7",
            foods: [WeighedRecord.Food(food: "white_rice", grams: 100, carbohydrate: truth)]
        )
    }
}
