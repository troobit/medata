import Foundation
import Testing
@testable import Estimation

/// The confidence factors, the value and the tier (estimation requirements, section 6).
struct ConfidenceTests {
    private let scoring = StandardConfidence()
    private let size = PixelSize(width: 2, height: 2)

    /// Scores and a mask of four pixels of white rice, every pixel as sure as the next.
    private func rice(score: Float16 = 10) -> (scores: ClassScores, mask: FoodMask) {
        var values = [Float16](repeating: 0, count: FoodList.classCount * size.count)
        for pixel in 0..<size.count { values[pixel] = score }
        return (
            ClassScores(classes: FoodList.classCount, size: size, photo: size, scores: values),
            FoodMask(size: size, photo: size, classes: [0, 0, 0, 0])
        )
    }

    private func result(
        chosen: MethodName = .depth, order: PathOrder = .default, coverage: Double? = 0.9,
        surface: SurfaceFacts? = SurfaceFacts(kind: .resting, source: "depth", residual: 0), notes: [Int: FoodNote] = [:], heightSteps: Int = 0
    ) -> VolumeResult {
        VolumeResult(chosen: chosen, order: order, surface: surface, depthCoverage: coverage, foodNotes: notes, heightSteps: heightSteps)
    }

    private func factors(_ result: VolumeResult, path: CapturePath = .oneView, top: Double = 0, oblique: Double? = nil) -> [String: Double] {
        let rice = rice()
        let list = scoring.factors(
            scores: rice.scores, top: rice.mask, oblique: nil, volume: result,
            capture: CaptureFacts(path: path, tiltDeviationTop: top, tiltDeviationOblique: oblique)
        )
        return Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0.value) })
    }

    @Test func everyNamedFactorIsReturnedInTheTablesOrder() {
        let rice = rice()
        let list = scoring.factors(
            scores: rice.scores, top: rice.mask, oblique: nil, volume: result(),
            capture: CaptureFacts(path: .oneView, tiltDeviationTop: 0, tiltDeviationOblique: nil)
        )
        #expect(list.map(\.name) == ["segmentation", "view", "scale", "surface", "occlusion", "tilt"])
    }

    // MARK: view

    @Test func viewIsByThePathAndTheFoodsSeenInOnePhotoOnly() {
        let rice = UInt8(0), milk = UInt8(FoodList.foods.firstIndex { $0.key == "milk" } ?? 0)
        let background = UInt8(FoodList.background), unknown = UInt8(FoodList.unknownFood), unsupported = UInt8(FoodList.unsupportedLiquid)
        func view(top: [UInt8], oblique: [UInt8]?, path: CapturePath = .twoView) -> Double? {
            let scores = self.rice().scores
            let list = scoring.factors(
                scores: scores, top: FoodMask(size: size, photo: size, classes: top),
                oblique: oblique.map { FoodMask(size: size, photo: size, classes: $0) }, volume: result(),
                capture: CaptureFacts(path: path, tiltDeviationTop: 0, tiltDeviationOblique: 0)
            )
            return list.first { $0.name == "view" }?.value
        }
        #expect(view(top: [rice, rice, rice, rice], oblique: nil, path: .oneView) == 0.90)
        #expect(view(top: [rice, rice, milk, background], oblique: [milk, rice, background, background]) == 1.00)
        // A liquid seen from above only lowers it as a solid does, whatever its note.
        #expect(view(top: [rice, rice, milk, background], oblique: [rice, rice, background, background]) == 0.75)
        #expect(view(top: [rice, unknown, background, background], oblique: [rice, background, background, background]) == 0.75)
        // A food seen only in the oblique photo is not measured and does not count; nor does unsupported liquid.
        #expect(view(top: [rice, unsupported, background, background], oblique: [rice, milk, background, background]) == 1.00)
    }

    // MARK: scale

    @Test(arguments: [MethodName.depth, .fused, .scaled])
    func scaleOfADepthMethodIsByDepthCoverage(method: MethodName) {
        for (coverage, expected) in [(1.0, 1.00), (0.80, 1.00), (0.79, 0.70), (0.50, 0.70), (0.49, 0.35), (0.30, 0.35)] {
            #expect(factors(result(chosen: method, coverage: coverage))["scale"] == expected)
        }
    }

    @Test func scaleOfTheOtherMethodsIsFixed() {
        #expect(factors(result(chosen: .card, coverage: nil))["scale"] == 1.00)
        #expect(factors(result(chosen: .stereo, coverage: nil))["scale"] == 0.70)
        #expect(factors(result(chosen: .own, coverage: nil))["scale"] == 0.50)
        #expect(factors(result(chosen: MethodName("lidar-mesh"), coverage: 1))["scale"] == 0.35)
    }

    @Test func aBlendTakesTheLowestOfItsMethods() {
        let blend = MethodName("depth+own")
        let order = PathOrder(entries: [.blend(blend, weights: [.depth: 0.5, .own: 0.5])])
        #expect(factors(result(chosen: blend, order: order, coverage: 0.9))["scale"] == 0.50)

        let sure = MethodName("depth+card")
        let sureOrder = PathOrder(entries: [.blend(sure, weights: [.depth: 0.5, .card: 0.5])])
        #expect(factors(result(chosen: sure, order: sureOrder, coverage: 0.6))["scale"] == 0.70)
    }

    // MARK: surface

    @Test func surfaceWithUsableDepthFallsWithTheResidual() throws {
        #expect(factors(result(surface: SurfaceFacts(kind: .resting, source: "depth", residual: 0)))["surface"] == 1)
        let five = try #require(factors(result(surface: SurfaceFacts(kind: .resting, source: "depth", residual: 5)))["surface"])
        #expect(abs(five - exp(-1)) < 1e-12)
        let surrounding = try #require(factors(result(surface: SurfaceFacts(kind: .surrounding, source: "depth", residual: 5)))["surface"])
        #expect(abs(surrounding - exp(-1) * 0.8) < 1e-12)
    }

    @Test func surfaceWithoutUsableDepthIsFixed() throws {
        #expect(factors(result(surface: SurfaceFacts(kind: .resting, source: "reconstruction", residual: 12)))["surface"] == 0.80)
        let surrounding = try #require(factors(result(surface: SurfaceFacts(kind: .surrounding, source: "reconstruction", residual: 1)))["surface"])
        #expect(abs(surrounding - 0.64) < 1e-12)
    }

    // MARK: occlusion and tilt

    @Test func occlusionNeedsFiveHeightStepPairsInOneView() {
        #expect(factors(result(heightSteps: 4))["occlusion"] == 1.00)
        #expect(factors(result(heightSteps: 5))["occlusion"] == 0.80)
        #expect(factors(result(heightSteps: 50), path: .twoView)["occlusion"] == 1.00)
    }

    @Test func tiltIsTheCosineOfTheLargerDeviation() throws {
        #expect(factors(result(), top: 0)["tilt"] == 1)
        let top = try #require(factors(result(), top: 20)["tilt"])
        #expect(abs(top - cos(20 * Double.pi / 180)) < 1e-12)
        let oblique = try #require(factors(result(), path: .twoView, top: 4, oblique: 12)["tilt"])
        #expect(abs(oblique - cos(12 * Double.pi / 180)) < 1e-12)
        let topLarger = try #require(factors(result(), path: .twoView, top: 9, oblique: 3)["tilt"])
        #expect(abs(topLarger - cos(9 * Double.pi / 180)) < 1e-12)
    }

    // MARK: segmentation

    @Test func segmentationIsTheMeanProbabilityOfTheAssignedClassOverListFoodPixels() throws {
        // Four pixels: rice sure, rice unsure, `Unknown food`, background. Only the two of rice count.
        var values = [Float16](repeating: 0, count: FoodList.classCount * size.count)
        values[0] = 20                                             // pixel 0: rice, all but certain
        values[FoodList.unknownFood * size.count + 2] = 20
        values[FoodList.background * size.count + 3] = 20
        let scores = ClassScores(classes: FoodList.classCount, size: size, photo: size, scores: values)
        // Pixel 1 has every class level, so rice has one part in the number of classes there.
        let mask = FoodMask(size: size, photo: size, classes: [0, 0, UInt8(FoodList.unknownFood), UInt8(FoodList.background)])
        let list = scoring.factors(
            scores: scores, top: mask, oblique: nil, volume: result(),
            capture: CaptureFacts(path: .oneView, tiltDeviationTop: 0, tiltDeviationOblique: nil)
        )
        let segmentation = try #require(list.first { $0.name == "segmentation" }?.value)
        #expect(abs(segmentation - (1 + 1 / Double(FoodList.classCount)) / 2) < 1e-6)
    }

    @Test func segmentationReadsTheClassTheMaskAssignsNotTheHighestScoring() throws {
        // The mask says pasta, as after a merge; the scores favour rice three to one.
        var values = [Float16](repeating: -100, count: FoodList.classCount)
        values[0] = Float16(log(3.0))
        values[2] = 0
        let one = PixelSize(width: 1, height: 1)
        let list = scoring.factors(
            scores: ClassScores(classes: FoodList.classCount, size: one, photo: one, scores: values),
            top: FoodMask(size: one, photo: one, classes: [2]), oblique: nil, volume: result(),
            capture: CaptureFacts(path: .oneView, tiltDeviationTop: 0, tiltDeviationOblique: nil)
        )
        let segmentation = try #require(list.first { $0.name == "segmentation" }?.value)
        #expect(abs(segmentation - 0.25) < 1e-3)
    }

    // MARK: value and tier

    @Test func combineIsTheGeometricMeanWithEachFactorAtLeastOneHundredth() {
        #expect(abs(Confidence.combine(segmentation: 0.81, geometry: 0.64).value - 0.72) < 1e-12)
        #expect(abs(Confidence.combine(segmentation: 0, geometry: 1).value - 0.1) < 1e-12)
        #expect(abs(Confidence.combine(segmentation: 0.001, geometry: 0.001).value - 0.01) < 1e-12)
    }

    @Test func theTierFromTheValue() {
        for (value, tier) in [(0.75, Tier.high), (0.7499, .moderate), (0.50, .moderate), (0.4999, .low), (0.20, .low), (0.1999, .veryLow)] {
            #expect(Tier.of(value: value) == tier)
        }
        #expect(Confidence.combine(segmentation: 0.75, geometry: 0.75).tier == .high)
        #expect(Confidence.combine(segmentation: 0.04, geometry: 0.04).tier == .veryLow)
    }

    @Test func theTierFromABoundTimesTheTotal() {
        for (total, tier) in [(50.0, Tier.high), (50.5, .moderate), (100, .moderate), (100.5, .low), (200, .low), (200.5, .veryLow)] {
            #expect(Tier.of(bound: 0.2, total: total) == tier)
        }
    }

    @Test func theBoundIsReadForTheChosenEntry() {
        let blend = MethodName("depth+fused")
        let order = PathOrder(
            entries: [.method(.depth), .blend(blend, weights: [.depth: 0.5, .fused: 0.5]), .remote("claude-sonnet-5-5", way: .named)],
            bounds: ["depth": 0.18, "depth+fused": 0.15, "remote:claude-sonnet-5-5:named": 0.22]
        )
        #expect(order.bound(for: .method(.depth)) == 0.18)
        #expect(order.bound(for: .blend(blend, weights: [:])) == 0.15)
        #expect(order.bound(for: .remote("claude-sonnet-5-5", way: .named)) == 0.22)
        #expect(order.bound(for: .remote("claude-sonnet-5-5", way: .whole)) == nil)
        #expect(order.bound(for: .method(.own)) == nil)
        #expect(order.bound(forChosen: blend) == 0.15)
        #expect(PathOrder.default.bound(forChosen: .depth) == nil)
    }
}
