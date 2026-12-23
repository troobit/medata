import Foundation
@testable import Estimation
@testable import Training

/// One 2-view attempt with every field set, built by hand.
enum TestAttempt {
    static let takenAt = Date(timeIntervalSince1970: 1_800_000_000.25)

    static let order = PathOrder(
        entries: [.method(.depth), .blend("depth+fused", weights: [.depth: 0.5, .fused: 0.5]), .remote("claude-sonnet-5-6", way: .named)],
        bounds: [:], setByUser: false
    )

    /// Rice and chips by three methods, and an `Unknown food`. By `depth` the total is 100 × 1.5 ×
    /// 0.8 × 30 % + 40 × 1.5 × 0.5 × 40 % = 48 g; `own` gives the chips no volume.
    static func estimate(chosen: MethodName? = .depth) -> Estimate {
        let mask = FoodMask(size: PixelSize(width: 4, height: 3), photo: PixelSize(width: 8, height: 6), classes: [33, 0, 0, 33, 7, 0, 34, 33, 7, 7, 34, 33])
        var estimate = Estimate(
            path: .twoView,
            foods: [
                food(1, "white_rice", volumes: [(.depth, 100), (.fused, 110), (.own, 90)], chosen: chosen),
                food(2, "chips", volumes: [(.depth, 40), (.fused, 50), (.own, nil)], chosen: chosen),
                food(3, nil, volumes: [(.depth, 20), (.fused, 20), (.own, 20)], chosen: chosen),
            ],
            chosenMethod: chosen, order: order, totals: Totals(), confidence: 0.61, tier: .moderate, tierBound: nil,
            segmentationFactor: 0.8, geometryFactor: 0.4651,
            factors: [ConfidenceFactor(name: "segmentation", value: 0.8), ConfidenceFactor(name: "view", value: 0.9), ConfidenceFactor(name: "scale", value: 0.5)],
            tiltDeviationTop: 1.25, tiltDeviationOblique: 3.5, surface: SurfaceFacts(kind: .resting, source: "depth", residual: 1.75),
            depthCoverage: 0.94, depthScaleFactor: 1.31, ownScale: 0.77, ownScaleReliability: 0.42, stereoPoints: 57, degraded: nil,
            unsupportedLiquid: true, stub: false,
            models: [
                RecordedModel(.segmenter, .bundled, "seg-1"), RecordedModel(.reconstruction, .bundled, "rec-2"),
                RecordedModel(.depthCompletion, .bundled, "pda-3"),
            ],
            foodListVersion: FoodList.version, foodDatabaseEdition: TestFoods.database.edition, buildStamp: "abc1234-20261224-101500",
            segmenterInputSide: 641, photoSize: PixelSize(width: 8, height: 6), top: mask, oblique: mask
        )
        estimate.totals = MealState(estimate: estimate, database: TestFoods.database).totals
        return estimate
    }

    private static func food(_ number: Int, _ key: String?, volumes: [(MethodName, Double?)], chosen: MethodName?) -> EstimatedFood {
        let food = key.flatMap(TestFoods.database.food)
        let calibrated = Calibrated(
            methods: volumes.map { MethodVolumes(method: $0.0, volumes: $0.1.map { [number: $0] } ?? [:], mayBeChosen: true) }, order: order
        )
        let mass = food.flatMap { food in chosen.flatMap { calibrated.volume(food: food, number: number, method: $0) }.map { $0 * food.density.value } }
        return EstimatedFood(
            number: number, origin: .device, food: key, name: food?.name ?? FoodList.unknownFoodName, kind: food == nil ? .unknown : .solid,
            volume: chosen.flatMap { calibrated.volume(food: nil, number: number, method: $0) }, mass: mass,
            carbohydrate: food.flatMap { food in mass.map { $0 * food.carbohydrate.value / 100 } }, protein: mass.map { $0 * 0.03 },
            fat: mass.map { $0 * 0.01 }, fibre: mass.map { $0 * 0.005 }, energy: mass.map { $0 * 5 }, composition: food.map(Composition.init),
            note: number == 2 ? .topDownOnly : nil,
            methods: volumes.map { method, volume in
                let factor = food?.calibration[method.rawValue]
                return FoodMethod(
                    method: method, volume: volume, factor: Calibrated.factor(food: food, method: method), status: factor?.status,
                    deviceVerified: factor?.deviceVerified
                )
            },
            others: [OtherFood(index: 1, thousandths: 120)]
        )
    }
}

extension MethodName: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) {
        self.init(value)
    }
}
