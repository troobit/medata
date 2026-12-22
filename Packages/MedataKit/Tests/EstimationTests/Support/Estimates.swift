import Foundation
@testable import Estimation

/// Estimates built without models, for the meal-state and signal tests.
enum Estimates {
    // The fixture is part of the test target; a failure to decode it is a broken fixture.
    static let database = try! FoodDatabase.load(Data(contentsOf: FoodDatabaseTests.fixture))

    static let bundled = ModelRun(role: .segmenter, identity: ModelIdentity(source: .bundled, version: "test"))
    static let at = Date(timeIntervalSince1970: 1_800_000_000)

    /// `database` with `key`'s calibration replaced by `factors`, by method name.
    static func calibrating(_ key: String, _ factors: [String: CalibrationFactor], in base: FoodDatabase = database) -> FoodDatabase {
        var database = base
        if let index = database.foods.firstIndex(where: { $0.id == key }) {
            database.foods[index].calibration = factors
        }
        return database
    }

    /// An estimate of `foods`, numbered from 1 in the order given: each a food-list index and its
    /// measured volume by `depth`, with `own` worked out at twice it. A nil volume is no volume.
    static func make(
        _ foods: [(classIndex: Int, volume: Double?)], chosen: MethodName = .depth, order: PathOrder = .default,
        notes: [Int: FoodNote] = [:], unsupportedLiquid: Bool = false, models: [ModelRun] = [bundled], database: FoodDatabase = database
    ) -> Estimate {
        let numbered = foods.enumerated().map { (number: $0.offset + 1, food: $0.element) }
        let depth = Dictionary(uniqueKeysWithValues: numbered.compactMap { item in item.food.volume.map { (item.number, $0) } })
        let result = VolumeResult(
            methods: [
                MethodVolumes(method: .depth, volumes: depth, mayBeChosen: true),
                MethodVolumes(method: .own, volumes: depth.mapValues { $0 * 2 }, mayBeChosen: true),
            ],
            chosen: chosen, order: order, refusal: nil, surface: SurfaceFacts(kind: .resting, source: "depth", residual: 1),
            depthCoverage: 0.9, depthScaleFactor: nil, ownScale: nil, ownScaleReliability: nil, scaleAtSurface: nil, stereoPoints: nil,
            foodNotes: notes, heightSteps: 0
        )
        var estimate = Estimate(
            path: .oneView, photoSize: PixelSize(width: 640, height: 480), tilt: TiltDeviations(top: 0, oblique: nil), models: models,
            foodListVersion: FoodList.version, foodDatabaseEdition: database.edition, buildStamp: "test"
        )
        estimate.chosen = chosen
        estimate.order = order
        estimate.unsupportedLiquid = unsupportedLiquid
        estimate.foods = numbered.map { item in
            EstimatedFood(
                number: item.number, classIndex: item.food.classIndex, food: database.food(classIndex: item.food.classIndex),
                result: result, others: []
            )
        }
        estimate.totals = MealState(estimate: estimate, database: database).totals
        return estimate
    }

    /// A correction by the user.
    static func user(_ change: Change) -> Correction {
        Correction(id: UUID(), at: at, author: .user, change: change)
    }

    /// A correction by a remote model.
    static func model(_ application: RemoteApplication) -> Correction {
        Correction(id: UUID(), at: at, author: .model(identifier: "claude-sonnet-5-5"), change: .remote(application))
    }

    /// Whether two values agree to a millionth.
    static func close(_ a: Double?, _ b: Double?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return abs(a - b) < 1e-6
    }
}
