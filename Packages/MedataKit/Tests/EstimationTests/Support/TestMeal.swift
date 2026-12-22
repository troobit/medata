import Foundation
@testable import Estimation

/// Estimates built by hand, for the tests of what is worked out from one.
enum TestMeal {
    /// A food row as the `nutrients` stage would make it: `volumes` are measured cm³ by method,
    /// and the row's figures are those of `chosen`.
    static func food(
        _ number: Int, _ key: String?, volumes: [(MethodName, Double?)], chosen: MethodName? = .depth, order: PathOrder = .default,
        note: FoodNote? = nil, in database: FoodDatabase
    ) -> EstimatedFood {
        let food = key.flatMap(database.food)
        let measured = volumes.map { MethodVolumes(method: $0.0, volumes: $0.1.map { [number: $0] } ?? [:], mayBeChosen: true) }
        let calibrated = Calibrated(methods: measured, order: order)
        let volume = chosen.flatMap { calibrated.volume(food: nil, number: number, method: $0) }
        let mass = food.flatMap { food in chosen.flatMap { calibrated.volume(food: food, number: number, method: $0) }.map { $0 * food.density.value } }
        func nutrient(_ value: KeyPath<Food, Sourced<Double>>) -> Double? {
            food.flatMap { food in mass.map { $0 * food[keyPath: value].value / 100 } }
        }
        return EstimatedFood(
            number: number, origin: .device, food: key, name: food?.name ?? FoodList.unknownFoodName,
            kind: food.map { $0.kind == .solid ? .solid : .liquid } ?? .unknown, volume: volume, mass: mass,
            carbohydrate: nutrient(\.carbohydrate), protein: nutrient(\.protein), fat: nutrient(\.fat), fibre: nutrient(\.fibre),
            energy: nutrient(\.energy), composition: food.map(Composition.init), note: note,
            methods: volumes.map { method, volume in
                let factor = food?.kind == .solid ? food?.calibration[method.rawValue] : nil
                return FoodMethod(
                    method: method, volume: volume, factor: Calibrated.factor(food: food, method: method), status: factor?.status,
                    deviceVerified: factor?.deviceVerified
                )
            },
            others: []
        )
    }

    /// A food measured by `depth` alone.
    static func food(_ number: Int, _ key: String?, volume: Double?, note: FoodNote? = nil, in database: FoodDatabase) -> EstimatedFood {
        food(number, key, volumes: [(.depth, volume)], note: note, in: database)
    }

    static func estimate(
        _ foods: [EstimatedFood], chosen: MethodName? = .depth, order: PathOrder = .default, in database: FoodDatabase
    ) -> Estimate {
        let size = PixelSize(width: 1, height: 1)
        var estimate = Estimate(
            path: .oneView, foods: foods, chosenMethod: chosen, order: order, totals: Totals(), confidence: 0.8, tier: .high, tierBound: nil,
            segmentationFactor: 0.8, geometryFactor: 0.8, factors: [], tiltDeviationTop: 0, tiltDeviationOblique: nil,
            surface: SurfaceFacts(kind: .resting, source: "depth", residual: 1), depthCoverage: 1, depthScaleFactor: nil, ownScale: nil,
            ownScaleReliability: nil, stereoPoints: nil, degraded: nil, unsupportedLiquid: false, stub: false,
            models: [RecordedModel(.segmenter, .bundled, "seg-1")], foodListVersion: FoodList.version,
            foodDatabaseEdition: database.edition, buildStamp: "", segmenterInputSide: 641, photoSize: size,
            top: FoodMask(size: size, photo: size, classes: [0]), oblique: nil
        )
        estimate.totals = MealState(estimate: estimate, database: database).totals
        return estimate
    }
}
