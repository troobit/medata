import Foundation

extension MealDraft {
    /// Applies a valid answer as one correction authored by the model by its exact identifier (10.1,
    /// 12.4), in `way`, and records how and by whom (12.9). The tier becomes the one the remote
    /// entry's measured bound gives with the total the answer makes, or none where the order holds no
    /// bound for it (6.3, 6.4). Nothing reaches the masks, the measured volumes, the confidence value
    /// or the degraded mark (12.6). Needs the request's record.
    @discardableResult
    public mutating func apply(answer: RemoteAnswer, way: RemoteWay, by applied: AppliedBy, at time: Date, database: FoodDatabase) -> Correction {
        let correction = take(answer, way: way, by: applied, at: time)
        let bound = remote.flatMap { estimate.order?.bounds[OrderEntry.remote(modelIdentifier: $0.modelIdentifier, way: way).key] }
        let total = MealState(estimate: estimate, corrections: [correction], database: database).totals.carbohydrate
        estimate.tierBound = bound
        estimate.tier = bound.flatMap { bound in total.map { Confidence.tier(bound: bound, carbohydrate: $0) } }
        return correction
    }

    /// `Use <model tag>`: the held answer applied by the user, in the way held (12.4).
    public mutating func useHeld(at time: Date, database: FoodDatabase) -> Correction? {
        guard let held else { return nil }
        return apply(answer: held.answer, way: held.way, by: .user, at: time, database: database)
    }

    /// The draft a capture leads to once its remote request has ended (12.4, 12.7, 12.8). After an
    /// estimate: the on-device estimate with the request's record, and a valid answer applied before
    /// the review in the way the order decides, or held. After a refusal that allows a request: the
    /// estimate a valid answer makes, or nil where there is none and the refusal stands.
    public static func afterRemote(
        input: CaptureInput, outcome: EstimateOutcome, answer: RemoteAnswer?, record: RemoteRecord, at time: Date, database: FoodDatabase
    ) -> MealDraft? {
        switch outcome {
        case .estimate(let estimate):
            var draft = MealDraft(input: input, estimate: estimate, corrections: [], remote: record)
            guard let answer, let order = estimate.order, let chosen = estimate.chosen else { return draft }
            switch RemoteApplication.decide(order: order, chosen: chosen, model: record.modelIdentifier) {
            case .apply(let way): draft.apply(answer: answer, way: way, by: .order, at: time, database: database)
            case .hold(let way): draft.held = HeldAnswer(answer: answer, way: way)
            }
            return draft
        case .refused(let reason, let partial?) where reason.allowsRemoteWithoutVolumes:
            guard let answer else { return nil }
            let estimate = Estimate.madeWithoutMeasurements(partial, database: database)
            var draft = MealDraft(input: input, estimate: estimate, corrections: [], remote: record)
            // Every food is the model's, whole; with no measurement there is no tier (6.4).
            draft.take(answer, way: .whole, by: .order, at: time)
            return draft
        default:
            return nil
        }
    }

    /// Appends the answer's one correction and records how it was applied.
    @discardableResult
    private mutating func take(_ answer: RemoteAnswer, way: RemoteWay, by applied: AppliedBy, at time: Date) -> Correction {
        guard let record = remote else { preconditionFailure("An answer is applied to a draft holding its request's record") }
        let correction = Correction(
            id: UUID(), at: time, author: .model(identifier: record.modelIdentifier),
            change: .remote(RemoteApplication(way: way, tag: record.tag, answer: answer))
        )
        corrections.append(correction)
        remote?.applied = applied
        remote?.way = way
        held = nil
        return correction
    }
}

extension Estimate {
    /// The estimate a valid answer makes after a refusal (12.8, 7.4): the refused capture's masks and
    /// facts, and each food found, by the food and name its pixels hold, with origin `remote` and
    /// nothing measured or worked out: the answer, applied whole, sets every row (12.12). No
    /// confidence, no tier, no chosen method, and the degraded mark `measurements`.
    static func madeWithoutMeasurements(_ partial: Estimate, database: FoodDatabase) -> Estimate {
        var estimate = partial
        estimate.confidence = nil
        estimate.tier = nil
        estimate.tierBound = nil
        estimate.chosen = nil
        estimate.scaleAtSurface = nil
        estimate.degraded = .measurements
        estimate.foods = partial.foods.map { found in
            EstimatedFood(
                number: found.number, origin: .remote, food: found.food, name: found.name, kind: found.kind, volume: nil, mass: nil,
                carbohydrate: nil, protein: nil, fat: nil, fibre: nil, energy: nil, composition: nil, note: nil, methods: found.methods,
                others: found.others
            )
        }
        estimate.totals = MealState(estimate: estimate, database: database).totals
        return estimate
    }
}
