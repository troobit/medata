import Foundation

/// A remote answer in a draft. Nothing here reaches the masks, the measured volumes, the scale,
/// the confidence value or the degraded mark (12.6).
extension MealDraft {
    /// Adds the answer as one correction authored by the model (12.4), and takes the tier from the
    /// measured bound of that way of that model, or none where the order holds no bound for it (6.4).
    public mutating func apply(_ answer: RemoteAnswer, way: RemoteWay, by applied: RemoteApplied, database: FoodDatabase, at date: Date = Date()) {
        guard let model = remote?.modelIdentifier, let tag = remote?.tag else { return }
        let correction = Correction(
            at: date, author: .model(identifier: model),
            change: .remote(RemoteApplication(way: way, tag: tag, foods: answer.foods, added: answer.added))
        )
        corrections.append(correction)
        remote?.applied = applied
        remote?.way = way
        heldAnswer = nil
        let bound = estimate.order.bound(for: .remote(model, way: way))
        let total = MealState(estimate: estimate, corrections: [correction], database: database).totals.carbohydrate
        // A meal made without measurements has no tier (7.4).
        if estimate.degraded == nil, let bound, let total {
            estimate.tier = .of(bound: bound, total: total)
            estimate.tierBound = bound
        } else {
            estimate.tier = nil
            estimate.tierBound = nil
        }
    }

    /// The answer held, applied by the user in the way of the model's highest entry in the order,
    /// or whole where the order holds none (12.4).
    public mutating func useHeldAnswer(database: FoodDatabase, at date: Date = Date()) {
        guard let heldAnswer, let remote else { return }
        apply(
            heldAnswer, way: RemoteApplication.wayWhenUsed(order: estimate.order, model: remote.modelIdentifier), by: .user,
            database: database, at: date
        )
    }

    /// The meal a valid answer makes of a refusal (12.8, 7.4): each of its foods is a row the model
    /// made, with no volume, and there is no confidence and no tier. The model's correction holds
    /// the outlines and the tag. `partial` is what was worked out before the refusal.
    init(refused partial: Estimate, input: CaptureInput, answer: RemoteAnswer, remote: RemoteRecord, database: FoodDatabase, at date: Date = Date()) {
        var estimate = partial
        estimate.foods = answer.added.enumerated().map { EstimatedFood(number: $0.offset + 1, answer: $0.element, database: database) }
        estimate.chosenMethod = nil
        estimate.confidence = nil
        estimate.segmentationFactor = nil
        estimate.geometryFactor = nil
        estimate.factors = []
        estimate.degraded = .measurements
        estimate.totals = MealState(estimate: estimate, database: database).totals
        self.init(estimate: estimate, input: input, remote: remote)
        let numbered = answer.added.enumerated().map { position, food in
            var food = food
            food.number = position + 1
            return food
        }
        apply(RemoteAnswer(foods: numbered), way: .whole, by: .order, database: database, at: date)
    }
}

extension EstimatedFood {
    /// A row made by a remote model alone. Its fat is its closest list food's, or none (5.8).
    init(number: Int, answer: RemoteFood, database: FoodDatabase) {
        let closest = answer.closest.flatMap(database.food)
        self.init(
            number: number, origin: .remote, food: closest?.id, name: answer.name,
            kind: closest.map { $0.kind == .solid ? .solid : .liquid } ?? .unknown, volume: nil, mass: answer.grams,
            carbohydrate: answer.carbohydrate, protein: nil, fat: closest.map { answer.grams * $0.fat.value / 100 }, fibre: nil, energy: nil,
            composition: nil, note: nil, methods: [], others: []
        )
    }
}
