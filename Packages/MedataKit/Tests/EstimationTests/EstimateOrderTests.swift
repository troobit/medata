import Foundation
import Testing
@testable import Estimation

/// The estimate order and the chosen method (4.17 to 4.19, 4.22, 13.12).
struct EstimateOrderTests {
    /// The design's example file.
    static let example = Data("""
    {
      "version": "2026-12-17.1",
      "paths": {
        "oneView": {
          "entries": [
            { "method": "depth" },
            { "blend": "depth+fused", "weights": { "depth": 0.5, "fused": 0.5 } },
            { "remote": "claude-sonnet-5-5", "way": "named" }
          ],
          "bounds": { "depth": 0.18, "remote:claude-sonnet-5-5:named": 0.22 }
        }
      }
    }
    """.utf8)

    static let blend = OrderEntry.blend(
        MethodName("depth+fused"), weights: [BlendWeight(method: .depth, weight: 0.5), BlendWeight(method: .fused, weight: 0.5)]
    )

    @Test func theDesignsExampleFileDecodes() throws {
        let lines = LogLines()
        let order = EstimateOrder.load(Self.example, log: lines.log)
        #expect(order.version == "2026-12-17.1")
        let oneView = try #require(order.paths[.oneView])
        #expect(oneView.entries == [.method(.depth), Self.blend, .remote(modelIdentifier: "claude-sonnet-5-5", way: .named)])
        #expect(oneView.bounds == ["depth": 0.18, "remote:claude-sonnet-5-5:named": 0.22])
        #expect(oneView.entries.map(\.key) == ["depth", "depth+fused", "remote:claude-sonnet-5-5:named"])
        #expect(!oneView.setByUser)
        #expect(order.paths[.twoView] == nil)
        #expect(lines.all.isEmpty)
    }

    @Test func aBlendsWeightsFollowTheOrderOfItsName() throws {
        let data = Data(#"{ "blend": "fused+depth+own", "weights": { "depth": 0.2, "own": 0.1, "fused": 0.7 } }"#.utf8)
        let entry = try JSONDecoder().decode(OrderEntry.self, from: data)
        guard case .blend(_, let weights) = entry else { Issue.record("Not a blend"); return }
        #expect(weights.map(\.method) == [.fused, .depth, .own])
        #expect(try JSONDecoder().decode(OrderEntry.self, from: JSONEncoder().encode(entry)) == entry)
    }

    @Test func theDefaultOrderIsUsedWhenTheFileIsAbsentDoesNotDecodeOrLacksThePath() {
        let methods = EstimateOrder.tableMethods
        #expect(PathOrder.default.entries == [.method(.depth), .method(.fused), .method(.scaled), .method(.card), .method(.stereo), .method(.own)])
        #expect(PathOrder.default.bounds.isEmpty && !PathOrder.default.setByUser)

        let absent = LogLines()
        #expect(EstimateOrder.load(nil, log: absent.log).order(for: .oneView, userOrder: nil, methods: methods) == .default)
        #expect(absent.all == ["event=order.default code=absent"])

        let broken = LogLines()
        let unreadable = EstimateOrder.load(Data("{ \"version\": 3 }".utf8), log: broken.log)
        #expect(unreadable.order(for: .twoView, userOrder: nil, methods: methods) == .default)
        #expect(broken.all == ["event=order.default code=undecodable"])

        let shipped = EstimateOrder.load(Self.example, log: LogLines().log)
        #expect(shipped.order(for: .twoView, userOrder: nil, methods: methods) == .default)
        #expect(shipped.order(for: .oneView, userOrder: nil, methods: methods) == shipped.paths[.oneView])
    }

    @Test func theUsersOrderReplacesItForBothPathsWithMethodsOnly() {
        let shipped = EstimateOrder.load(Self.example, log: LogLines().log)
        let user: [MethodName] = [.own, .depth, .own]
        let methods = EstimateOrder.tableMethods + [MethodName("trial")]
        let oneView = shipped.order(for: .oneView, userOrder: user, methods: methods)
        let expected: [OrderEntry] = [.own, .depth, .fused, .scaled, .card, .stereo, MethodName("trial")].map(OrderEntry.method)
        #expect(oneView.entries == expected)
        #expect(oneView.setByUser)
        // Bounds are still the build's.
        #expect(oneView.bounds == shipped.paths[.oneView]?.bounds)
        let twoView = shipped.order(for: .twoView, userOrder: user, methods: methods)
        #expect(twoView.entries == expected)
        #expect(twoView.bounds.isEmpty && twoView.setByUser)
    }

    @Test func settingsListsTheMethodsInTheOrderInEffectThenThoseItLacks() throws {
        let order = try JSONDecoder().decode(EstimateOrder.self, from: Self.example)
        let methods = EstimateOrder.tableMethods
        #expect(order.methods(for: .oneView, userOrder: nil, methods: methods) == [.depth, .fused, .scaled, .card, .stereo, .own])
        #expect(order.methods(for: .twoView, userOrder: nil, methods: methods) == methods)
        let user: [MethodName] = [.own, .card]
        #expect(order.methods(for: .oneView, userOrder: user, methods: methods) == [.own, .card, .depth, .fused, .scaled, .stereo])
        #expect(order.methods(for: .twoView, userOrder: user, methods: methods) == [.own, .card, .depth, .fused, .scaled, .stereo])
        #expect(order.methods(for: .oneView, userOrder: [MethodName("gone"), .stereo], methods: methods).first == .stereo)
    }

    /// Settings lists only the methods the build carries: the default order's others are left out.
    @Test func settingsListsOnlyTheMethodsTheBuildCarries() {
        #expect(EstimateOrder.default.methods(for: .oneView, userOrder: nil, methods: [.depth, .fused, .scaled, .own]) == [.depth, .fused, .scaled, .own])
        #expect(EstimateOrder.default.methods(for: .twoView, userOrder: [.own, .card], methods: [.depth, .own]) == [.own, .depth])
    }

    @Test func theChosenEntryIsTheFirstMethodOrBlendThatMayBeChosen() {
        let order = PathOrder(
            entries: [.remote(modelIdentifier: "m", way: .whole), .method(.own), Self.blend, .method(.depth)], bounds: [:], setByUser: false
        )
        let own = MethodVolumes(method: .own, volumes: [1: 50], mayBeChosen: true)
        let unreliable = MethodVolumes(method: .own, volumes: [1: 50], mayBeChosen: false)
        let depth = MethodVolumes(method: .depth, volumes: [1: 40], mayBeChosen: true)
        let fused = MethodVolumes(method: .fused, volumes: [1: 42], mayBeChosen: true)
        // The remote entry is passed over.
        #expect(order.chosen(from: [depth, own]) == .method(.own))
        // A blend needs every method it names.
        #expect(order.chosen(from: [depth, unreliable]) == .method(.depth))
        #expect(order.chosen(from: [depth, fused, unreliable]) == Self.blend)
        // A method outside the order is worked out and never chosen; with none the result is nil.
        let scaled = MethodVolumes(method: .scaled, volumes: [1: 45], mayBeChosen: true)
        #expect(order.chosen(from: [scaled, unreliable]) == nil)
        #expect(order.chosen(from: []) == nil)
    }
}

/// A measured volume meets its factor in one place (4.8, 4.22, 10.5).
struct CalibratedTests {
    static func food(_ key: String, calibration: [String: Double]) throws -> Food {
        let database = try FoodDatabase.load(Data(contentsOf: FoodDatabaseTests.fixture))
        var food = try #require(database.foods.first { $0.id == key })
        food.calibration = calibration.mapValues { CalibrationFactor(factor: $0, status: .calibrated, deviceVerified: false) }
        return food
    }

    static let result = VolumeResult(
        methods: [
            MethodVolumes(method: .depth, volumes: [1: 100, 2: 80], mayBeChosen: true),
            MethodVolumes(method: .fused, volumes: [1: 120], mayBeChosen: true),
        ],
        chosen: .depth,
        order: PathOrder(
            entries: [.blend(MethodName("depth+fused"), weights: [BlendWeight(method: .depth, weight: 1), BlendWeight(method: .fused, weight: 3)])],
            bounds: [:], setByUser: false
        ),
        refusal: nil, surface: nil, depthCoverage: nil, depthScaleFactor: nil, ownScale: nil, ownScaleReliability: nil,
        scaleAtSurface: nil, stereoPoints: nil, foodNotes: [:], heightSteps: 0
    )

    @Test func aMeasuredVolumeIsMultipliedByTheFoodsFactorForTheMethod() throws {
        let rice = try Self.food("white_rice", calibration: ["depth": 1.1, "fused": 0.9])
        #expect(Calibrated.volume(of: 1, food: rice, by: .depth, in: Self.result) == 100 * 1.1)
        #expect(Calibrated.volume(of: 1, food: rice, by: .fused, in: Self.result) == 120 * 0.9)
        // No volume by the method, or a method not worked out, gives none.
        #expect(Calibrated.volume(of: 2, food: rice, by: .fused, in: Self.result) == nil)
        #expect(Calibrated.volume(of: 1, food: rice, by: .own, in: Self.result) == nil)
    }

    @Test func aLiquidUnknownFoodOrFoodWithNoEntryUsesOne() throws {
        let milk = try Self.food("milk", calibration: ["depth": 1.5])
        let pasta = try Self.food("pasta", calibration: ["fused": 1.5])
        #expect(Calibrated.volume(of: 1, food: milk, by: .depth, in: Self.result) == 100)
        #expect(Calibrated.volume(of: 1, food: nil, by: .depth, in: Self.result) == 100)
        #expect(Calibrated.volume(of: 1, food: pasta, by: .depth, in: Self.result) == 100)
    }

    @Test func aBlendIsTheWeightedMeanOfItsMethodsCalibratedVolumes() throws {
        let rice = try Self.food("white_rice", calibration: ["depth": 1.1, "fused": 0.9])
        let blend = MethodName("depth+fused")
        let expected = (1 * 110.0 + 3 * 108.0) / 4
        #expect(abs(try #require(Calibrated.volume(of: 1, food: rice, by: blend, in: Self.result)) - expected) < 1e-12)
        // Food 2 has no `fused` volume, so the blend gives it none.
        #expect(Calibrated.volume(of: 2, food: rice, by: blend, in: Self.result) == nil)
    }
}
