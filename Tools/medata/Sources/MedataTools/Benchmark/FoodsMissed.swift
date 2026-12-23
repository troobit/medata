import Estimation
import Foundation
import Training

/// A weighed food an estimate has no figure for (8.12).
struct MissedFood {
    enum Kind: String {
        /// Its row was `Unknown food`, whatever the user then called it.
        case unknown
        /// The user changed its row to a food the segmenter has no class for.
        case notInTheFoodList = "not in the food list"
        /// The food finder gave its area to another food.
        case merged
        case notDetected = "not detected"
    }

    var kind: Kind
    /// The name the user gave it, or `Unknown food` where there is none.
    var food: String
    /// Nothing where it was not weighed.
    var grams: Int?
    var carbohydrate: Double?
}

extension MissedFood {
    /// The foods of a weighed record that a replayed estimate does not have. `bundle` tells which
    /// row of the phone's own estimate each was weighed as.
    static func missed(
        by estimate: Estimate, found: FoundFoods, of record: WeighedRecord, corrections: [Correction], in bundle: CaptureBundle
    ) throws -> [MissedFood] {
        let database = try FoodDatabase.decode(bundle.foodDatabase)
        var rows: [MealState.Row] = []
        if case .estimate(let phone) = bundle.outcome {
            rows = MealState(estimate: phone, corrections: corrections, database: database).rows.filter { !$0.removed }
        }
        let estimatedByPhone = Set(rows.compactMap { $0.estimated?.food })
        let detected = Set(estimate.foods.compactMap(\.food))
        let hasUnknown = estimate.foods.contains { $0.food == nil }
        let merged = Set((found.mergedAwayTop + found.mergedAwayOblique).filter(FoodList.isListFood).map { FoodList.foods[$0].key })

        return record.foods.compactMap { weighed in
            // The sheet lists a row by its food in the database, or by its shown name (Q65).
            let row = rows.firstIndex { $0.name == weighed.food || $0.food == weighed.food }.map { rows.remove(at: $0) }
            // Nothing for a row the phone did not estimate.
            let phone = row?.estimated.map { (food: $0.food, isUnknown: $0.food == nil) }

            let kind: Kind
            // The same food can have been found elsewhere on the plate too.
            if phone?.isUnknown == true, hasUnknown, !detected.contains(weighed.food) || estimatedByPhone.contains(weighed.food) {
                kind = .unknown
            } else if detected.contains(weighed.food) {
                return nil
            } else if phone?.food != nil, FoodList.index(of: weighed.food) == nil {
                kind = .notInTheFoodList
            } else {
                kind = merged.contains(weighed.food) ? .merged : .notDetected
            }
            return MissedFood(
                kind: kind, food: database.food(weighed.food)?.name ?? weighed.food, grams: weighed.grams, carbohydrate: weighed.carbohydrate
            )
        }
    }
}

/// The foods missed over the captures of a corpus, by what was missed and why.
struct FoodsMissed {
    private struct Key: Hashable {
        var source: ModelSource
        var kind: MissedFood.Kind
        var food: String
    }

    private struct Sum {
        var captures: Set<UUID> = []
        var grams: Int?
        var carbohydrate: Double?
    }

    private var held: [Key: Sum] = [:]

    mutating func add(_ foods: [MissedFood], of attempt: UUID, source: ModelSource) {
        for food in foods {
            var sum = held[Key(source: source, kind: food.kind, food: food.food)] ?? Sum()
            sum.captures.insert(attempt)
            if let grams = food.grams { sum.grams = (sum.grams ?? 0) + grams }
            if let carbohydrate = food.carbohydrate { sum.carbohydrate = (sum.carbohydrate ?? 0) + carbohydrate }
            held[Key(source: source, kind: food.kind, food: food.food)] = sum
        }
    }

    /// The most carbohydrate missed first; then, where it is the same or not known, the most captures.
    var table: Table {
        let lines = held.sorted { a, b in
            let (x, y) = ((a.value.carbohydrate ?? -1, a.value.captures.count), (b.value.carbohydrate ?? -1, b.value.captures.count))
            return x != y ? x > y : (a.key.food, a.key.kind.rawValue, a.key.source.rawValue) < (b.key.food, b.key.kind.rawValue, b.key.source.rawValue)
        }
        return Table(title: "foods_missed", columns: ["models", "food", "missed_as", "captures", "grams", "carbohydrate"], rows: lines.map { key, sum in
            [
                .text(key.source.rawValue), .text(key.food), .text(key.kind.rawValue), .integer(sum.captures.count),
                sum.grams.map(Cell.integer) ?? .absent, .optional(sum.carbohydrate),
            ]
        })
    }
}
