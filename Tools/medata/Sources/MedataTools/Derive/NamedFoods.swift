import Estimation
import Foundation
import Training

/// What the food of each region of a capture was said to be, and by whom (15.10).
///
/// It follows the corrections as `MealState` does, without the figures. `MealState` gives a row to
/// whoever last set its name or its amount, and here only who named the food counts.
struct NamedFoods {
    /// One detected food, or after a refusal one food a remote model outlined.
    struct Region {
        var number: Int
        /// As estimated: a key of the food list, or nothing for `Unknown food`.
        var estimated: String?
        /// As the meal shows it: a key of the food database, or nothing for any other name.
        var food: String?
        var isUsers = false
        var isRemoved = false
        /// In the photo's unit square, for a food that has no pixels in the phone's mask.
        var outline: [PixelPoint]?
    }

    struct Label: Equatable {
        var food: String
        /// `user`, `weighed` or a remote model's identifier.
        var source: String
    }

    private(set) var regions: [Region]
    /// What a remote model called the food of a region, applied or not.
    private var answers: [Int: Label] = [:]
    private let weighed: Set<String>

    /// `foods` are the detected foods by number; none after a refusal, where the regions are those
    /// of the answer that became the meal.
    init(_ foods: [(number: Int, food: String?)], corrections: [Correction], remote: [RemoteRecord], weighed: WeighedRecord?) {
        regions = foods.map { Region(number: $0.number, estimated: $0.food, food: $0.food) }
        // A partial record is truth only for the foods that have a mass (13.2).
        self.weighed = Set((weighed?.foods ?? []).filter { $0.grams != nil }.map(\.food))
        for record in remote {
            guard let answer = record.keptAnswer else { continue }
            take(answer.foods, from: record.modelIdentifier)
        }
        for correction in corrections { apply(correction) }
    }

    /// The label of a region: the user's choice, then what was weighed, then a remote model's name.
    /// Nothing for a food outside the food list (Q60), and nothing for one the user removed.
    func label(of region: Region) -> Label? {
        guard !region.isRemoved else { return nil }
        let label = if region.isUsers {
            region.food.map { Label(food: $0, source: "user") }
        } else if let food = region.food, weighed.contains(food) {
            Label(food: food, source: "weighed")
        } else {
            answers[region.number]
        }
        return label.flatMap { FoodList.index(of: $0.food) == nil ? nil : $0 }
    }

    /// The numbers of the regions the meal shows as a food.
    func numbers(of food: String) -> Set<Int> {
        Set(regions.filter { !$0.isRemoved && $0.food == food }.map(\.number))
    }

    private mutating func take(_ foods: [RemoteFood], from model: String) {
        for food in foods {
            guard let number = food.number, let closest = food.closest else { continue }
            answers[number] = Label(food: closest, source: model)
        }
    }

    private mutating func apply(_ correction: Correction) {
        switch correction.change {
        case .food(let row, .listed(let key), _): name(row, key)
        case .food(let row, .named, _): name(row, nil)
        // `Keep <estimated name>` is the user naming the food as estimated.
        case .keepEstimate(let row): name(row, regions.first { $0.number == row }?.estimated)
        case .remove(let row): change(row) { $0.isRemoved = true }
        case .restore(let row): change(row) { $0.isRemoved = false }
        case .remote(let application):
            if case .model(let identifier) = correction.author { take(application.foods, from: identifier) }
            for answer in application.foods { apply(answer, way: application.way) }
        // None names the food of a region. A food added by hand has none.
        case .amount, .portion, .add, .split, .merge: break
        }
    }

    private mutating func apply(_ answer: RemoteFood, way: RemoteWay) {
        guard let number = answer.number else { return }
        if !regions.contains(where: { $0.number == number }) {
            guard let outline = answer.outline else { return }
            regions.append(Region(number: number, outline: outline))
        }
        guard way == .whole || answer.closest != nil else { return }
        change(number) { ($0.food, $0.isUsers) = (answer.closest, false) }
    }

    private mutating func name(_ row: Int, _ food: String?) {
        change(row) { ($0.food, $0.isUsers) = (food, true) }
    }

    private mutating func change(_ row: Int, _ change: (inout Region) -> Void) {
        guard let index = regions.firstIndex(where: { $0.number == row }) else { return }
        change(&regions[index])
    }
}

extension RemoteRecord {
    /// The answer, where there was a valid one. Its outlines are in the unit square of the image sent.
    var keptAnswer: RemoteAnswer? {
        guard outcome == .answered, let answer else { return nil }
        return try? JSONDecoder().decode(RemoteAnswer.self, from: Data(answer.utf8))
    }
}
