import Foundation
import Platform
import Testing
@testable import Estimation

/// `EstimateOrder`, the chosen method and `Calibrated` (estimation design: The estimate order and the chosen method).
struct EstimateOrderTests {
    /// The design's example file.
    private let example = Data("""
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

    private let blend = MethodName("depth+fused")

    private func volumes(_ method: MethodName, _ volumes: [Int: Double] = [1: 100], mayBeChosen: Bool = true) -> MethodVolumes {
        MethodVolumes(method: method, volumes: volumes, mayBeChosen: mayBeChosen)
    }

    // MARK: the file

    @Test func theDesignsExampleFileDecodes() throws {
        let order = try JSONDecoder().decode(EstimateOrder.self, from: example)
        #expect(order.version == "2026-12-17.1")
        let path = try #require(order.paths[.oneView])
        #expect(path.entries == [
            .method(.depth), .blend(blend, weights: [.depth: 0.5, .fused: 0.5]), .remote("claude-sonnet-5-5", way: .named),
        ])
        #expect(path.bounds == ["depth": 0.18, "remote:claude-sonnet-5-5:named": 0.22])
        #expect(!path.setByUser)
        #expect(order.paths[.twoView] == nil)
    }

    @Test func anOrderIsTheSameAfterEncodingAndDecoding() throws {
        let order = try JSONDecoder().decode(EstimateOrder.self, from: example)
        #expect(try JSONDecoder().decode(EstimateOrder.self, from: JSONEncoder().encode(order)) == order)
        let user = order.path(.oneView, userOrder: [.own])
        #expect(try JSONDecoder().decode(PathOrder.self, from: JSONEncoder().encode(user)) == user)
    }

    @Test func theDefaultOrderIsUsedWhenTheFileIsAbsentDoesNotDecodeOrLacksThePath() throws {
        let expected = PathOrder(
            entries: [.method(.depth), .method(.fused), .method(.scaled), .method(.card), .method(.stereo), .method(.own)], bounds: [:],
            setByUser: false
        )
        #expect(PathOrder.default == expected)
        #expect(EstimateOrder.defaultMethods.map(\.rawValue) == ["depth", "fused", "scaled", "card", "stereo", "own"])

        let lines = Recorder<String>()
        let log = Log(category: "Capture") { _, line in lines.add(line) }
        for file in [nil, Data("{ not an order".utf8)] {
            let order = EstimateOrder.bundled(file, log: log)
            for path in CapturePath.allCases {
                #expect(order.path(path) == expected)
            }
        }
        // Each failure is logged once.
        #expect(lines.all.count == 2)
        #expect(lines.all == ["event=order.default code=absent", "event=order.default code=undecodable"])

        let shipped = EstimateOrder.bundled(example, log: log)
        #expect(lines.all.count == 2)
        #expect(shipped.path(.oneView).entries.count == 3)
        #expect(shipped.path(.twoView) == expected)
    }

    // MARK: the user's order

    @Test func theUsersOrderReplacesTheBuildsForBothPaths() throws {
        let order = try JSONDecoder().decode(EstimateOrder.self, from: example)
        for path in CapturePath.allCases {
            let read = order.path(path, userOrder: [.own, .fused])
            // Methods only, in the user's sequence, then the build's methods it lacks.
            #expect(read.entries == [.method(.own), .method(.fused), .method(.depth), .method(.scaled), .method(.card), .method(.stereo)])
            #expect(read.setByUser)
        }
        // Bounds are still the build's file's.
        #expect(order.path(.oneView, userOrder: [.own]).bounds == ["depth": 0.18, "remote:claude-sonnet-5-5:named": 0.22])
        #expect(order.path(.twoView, userOrder: [.own]).bounds.isEmpty)
    }

    @Test func theUsersOrderGainsAMethodTheBuildCarriesBeyondTheTable() {
        let extra = MethodName("extra")
        let read = EstimateOrder.default.path(.oneView, userOrder: [extra, .depth], carried: [.depth, .fused, extra])
        #expect(read.entries == [.method(extra), .method(.depth), .method(.fused)])
    }

    // MARK: the chosen method

    @Test func theChosenMethodIsTheFirstEntryThatMayBeChosen() {
        let order = PathOrder.default
        #expect(order.chosen(among: [volumes(.own), volumes(.scaled), volumes(.fused)]) == .method(.fused))
        // Worked out, but not to be chosen.
        #expect(order.chosen(among: [volumes(.depth, mayBeChosen: false), volumes(.own)]) == .method(.own))
        #expect(order.chosen(among: [volumes(.own, mayBeChosen: false)]) == nil)
        #expect(order.chosen(among: []) == nil)
    }

    @Test func remoteEntriesArePassedOverAndAMethodOutsideTheOrderIsNeverChosen() {
        let order = PathOrder(entries: [.remote("claude-sonnet-5-5", way: .whole), .method(.fused), .method(.depth)])
        #expect(order.chosen(among: [volumes(.depth), volumes(.fused)]) == .method(.fused))
        #expect(order.chosen(among: [volumes(.own), volumes(MethodName("extra"))]) == nil)
        #expect(PathOrder(entries: [.remote("claude-sonnet-5-5", way: .whole)]).chosen(among: [volumes(.depth)]) == nil)
    }

    @Test func aBlendMayBeChosenOnlyWhenEveryMethodItNamesWasWorkedOut() {
        let entry = OrderEntry.blend(blend, weights: [.depth: 0.5, .fused: 0.5])
        let order = PathOrder(entries: [entry, .method(.own)])
        #expect(order.chosen(among: [volumes(.depth), volumes(.fused), volumes(.own)]) == entry)
        #expect(order.chosen(among: [volumes(.depth), volumes(.own)]) == .method(.own))
        #expect(entry.name == blend)
    }

    /// What training's completion rate counts (training 14.3): a blend by its methods, a method by its own mark.
    @Test func theChoosableAreTheMethodsThatMayBeChosenThenTheBlendsWhoseMethodsWereWorkedOut() {
        let order = PathOrder(entries: [
            .blend(blend, weights: [.depth: 0.5, .fused: 0.5]), .method(.own), .blend(MethodName("own+card"), weights: [.own: 0.5, .card: 0.5]),
            .remote("claude-sonnet-5-5", way: .whole),
        ])
        #expect(order.choosable(among: [volumes(.depth), volumes(.fused, mayBeChosen: false), volumes(.own)]) == [.depth, .own, blend])
        #expect(order.choosable(among: [volumes(.own, mayBeChosen: false)]) == [])
        #expect(order.choosable(among: []) == [])
    }

    // MARK: Calibrated

    private func food(_ kind: FoodKind, factors: [String: Double]) -> Food {
        let value = Sourced(value: 1.0, source: "test")
        return Food(
            id: "white_rice", name: "White rice", kind: kind, density: value, energy: value, carbohydrate: value, protein: value, fat: value,
            fibre: value, serving: nil, usual: nil,
            calibration: factors.mapValues { CalibrationFactor(factor: $0, status: .calibrated, deviceVerified: false) }
        )
    }

    @Test func aCalibratedVolumeIsTheMeasuredVolumeTimesTheFoodsFactorForTheMethod() {
        let calibrated = Calibrated(methods: [volumes(.depth, [1: 100, 2: 40]), volumes(.own, [1: 80])], order: .default)
        let rice = food(.solid, factors: ["depth": 1.2])
        #expect(calibrated.volume(food: rice, number: 1, method: .depth) == 120)
        #expect(calibrated.volume(food: rice, number: 2, method: .depth) == 48)
        // No entry for the method, a liquid, and `Unknown food` each use 1.
        #expect(calibrated.volume(food: rice, number: 1, method: .own) == 80)
        #expect(calibrated.volume(food: food(.liquid, factors: ["depth": 1.2]), number: 1, method: .depth) == 100)
        #expect(calibrated.volume(food: nil, number: 1, method: .depth) == 100)
        // A food the method gives no volume, and a method not worked out.
        #expect(calibrated.volume(food: rice, number: 2, method: .own) == nil)
        #expect(calibrated.volume(food: rice, number: 1, method: .fused) == nil)
    }

    @Test func aBlendsVolumeIsTheWeightedMeanOfItsMethodsCalibratedVolumes() {
        let order = PathOrder(entries: [.blend(blend, weights: [.depth: 0.75, .fused: 0.25]), .method(.depth)])
        let calibrated = Calibrated(methods: [volumes(.depth, [1: 100, 2: 40]), volumes(.fused, [1: 60])], order: order)
        let rice = food(.solid, factors: ["depth": 1.2, "fused": 2])
        // 0.75 × 100 × 1.2 + 0.25 × 60 × 2.
        #expect(calibrated.volume(food: rice, number: 1, method: blend) == 120)
        #expect(calibrated.volume(food: nil, number: 1, method: blend) == 90)
        // Nothing where any of its methods has none.
        #expect(calibrated.volume(food: rice, number: 2, method: blend) == nil)
        let partly = Calibrated(methods: [volumes(.depth, [1: 100])], order: order)
        #expect(partly.volume(food: rice, number: 1, method: blend) == nil)
        // A name the order does not hold is no blend.
        #expect(calibrated.volume(food: rice, number: 1, method: MethodName("other")) == nil)
    }

    @Test func calibratedReadsAVolumeResult() {
        let result = VolumeResult(methods: [volumes(.depth, [1: 100])], chosen: .depth, order: .default)
        #expect(Calibrated(result).volume(food: nil, number: 1, method: .depth) == 100)
    }
}
