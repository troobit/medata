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

extension TestAttempt {
    static let mapSize = PixelSize(width: 4, height: 3)
    static let photoSize = PixelSize(width: 8, height: 6)

    /// Two photos, each with depth, the card and the user's own order.
    static func input(_ attempt: UUID = UUID()) -> CaptureInput {
        let lens = LensParameters(fx: 301.5, fy: 302.25, cx: 4.125, cy: 3, size: photoSize)
        func frame(_ role: PhotoRole) -> CapturedFrame {
            CapturedFrame(
                role: role, takenAt: role == .topDown ? takenAt : takenAt + 4, photo: Data((0..<200).map { UInt8($0) + (role == .topDown ? 0 : 50) }),
                size: photoSize, lens: lens,
                pose: CameraPose(worldFromCamera: .rotation(about: Vector3(1, 0.1, 0), degrees: role == .topDown ? 91 : 118, translation: Vector3(1, 350.5, -2))),
                depth: DepthMap(
                    size: mapSize, lens: lens.scaled(to: mapSize), millimetres: [350, 349.5, .nan, 351, 350, 350, 320.25, .nan, 350, 350, 350, 350],
                    confidence: [2, 2, 0, 1, 2, 2, 2, 0, 2, 2, 2, 2]
                ),
                sessionGeneration: 3, displayOrientation: .right
            )
        }
        return CaptureInput(
            attempt: attempt, path: .twoView, top: frame(.topDown), oblique: frame(.oblique),
            card: CardCorners(points: [PixelPoint(x: 1, y: 1), PixelPoint(x: 5.5, y: 1), PixelPoint(x: 5.5, y: 4), PixelPoint(x: 1, y: 4)]),
            settings: CaptureSettings(path: .twoView, hasDepthSensor: true, obliqueTiltUnlocked: true, estimateOrder: [.fused, .depth])
        )
    }

    static func outputs(_ estimate: Estimate) -> ModelOutputs {
        func scores(_ offset: Int) -> ClassScores {
            ClassScores(
                classes: FoodList.classCount, size: mapSize, photo: photoSize,
                scores: (0..<(FoodList.classCount * mapSize.count)).map { Float16($0 % 97 + offset) / 8 }
            )
        }
        return ModelOutputs(
            segmenter: ModelIdentity(source: .bundled, version: "seg-1"), segmenterInputSide: 641, top: scores(0), oblique: scores(5),
            foods: FoundFoods(
                top: estimate.top, oblique: estimate.oblique, foods: [DetectedFood(number: 1, index: 0), DetectedFood(number: 2, index: 7), DetectedFood(number: 3, index: FoodList.unknownFood)],
                unsupportedLiquidSeen: true, refusal: nil, mergedAwayTop: [3], mergedAwayOblique: [4]
            ),
            otherFoods: estimate.foods.map(\.others),
            volume: VolumeModelOutput(
                models: Array(estimate.models.dropFirst()),
                blobs: ["reconstruction": Data(#"{"reliability":0.42}"#.utf8), "completion": Data((0..<97).map { UInt8($0) }), "stereo": Data("[]".utf8)],
                runs: shapeModels
            )
        )
    }

    static let remote = RemoteRecord(
        provider: "anthropic", modelIdentifier: "claude-sonnet-5-6", tag: "sonnet5.6", wordingVersion: "2", sentAt: takenAt + 9, durationMs: 4200,
        inputTokens: 1800, outputTokens: 240, answer: #"{"foods":[]}"#, outcome: .answered, applied: nil, way: nil, reason: nil
    )

    static let durations = Stage.allCases.enumerated().map { StageDuration(stage: $1, milliseconds: 100 + $0) }

    static let shapeModels = [
        ModelRun(role: .reconstruction, result: .answered, milliseconds: 2150), ModelRun(role: .depthCompletion, result: .answered, milliseconds: 640),
    ]

    /// The attempt with every field set. `outcome` gives what it came to; without one it is the estimate.
    static func record(
        _ attempt: UUID = UUID(), sources: [ModelSource] = [.bundled, .bundled, .bundled], outcome: ((Estimate) -> EstimateOutcome)? = nil
    ) -> AttemptRecord {
        var estimate = estimate()
        for (index, source) in sources.enumerated() { estimate.models[index].identity.source = source }
        var outputs = outputs(estimate)
        outputs.segmenter.source = sources[0]
        return AttemptRecord(
            input: input(attempt), modelOutputs: outputs, outcome: outcome?(estimate) ?? .estimate(estimate), scaleAtSurface: 0.73, remote: remote,
            durations: durations,
            context: AttemptContext(
                foodDatabase: try! TestFoods.database.encoded(), foodDatabaseEdition: TestFoods.database.edition,
                order: EstimateOrder(version: "order-4", paths: [.twoView: order]), foodListVersion: FoodList.version, buildStamp: estimate.buildStamp
            ),
            choosable: [.depth, .fused, "depth+fused"], shapeModels: shapeModels, leastMemory: 912_000_000
        )
    }

    /// The review's draft of the attempt's estimate.
    static func draft(_ attempt: UUID = UUID()) -> MealDraft {
        MealDraft(estimate: estimate(), input: input(attempt))
    }
}

// Named with their modules, as the tests of `Tools/medata`, another package, build this file too.
extension Estimation.MethodName: Swift.ExpressibleByStringLiteral {
    public init(stringLiteral value: String) {
        self.init(value)
    }
}
