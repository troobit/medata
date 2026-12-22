import Foundation
import Testing
@testable import Estimation

/// Confidence and its tier (6.1 to 6.4).
struct ConfidenceTests {
    static let scoring = StandardConfidence()
    /// One pixel of white rice, so the segmentation factor stays out of the way.
    static let scores = Scores.classes(width: 1, height: 1) { _, _ in Scores.rice }
    static let mask = Scores.mask(width: 1, height: 1) { _, _ in Scores.rice }

    /// A volume result with the facts the geometry factors read.
    static func volume(
        chosen: MethodName = .depth, coverage: Double? = 0.9, surface: SurfaceFacts? = SurfaceFacts(kind: .resting, source: "depth", residual: 0),
        notes: [Int: FoodNote] = [:], heightSteps: Int = 0, order: PathOrder = .default
    ) -> VolumeResult {
        VolumeResult(
            methods: [], chosen: chosen, order: order, refusal: nil, surface: surface, depthCoverage: coverage, depthScaleFactor: nil,
            ownScale: nil, ownScaleReliability: nil, scaleAtSurface: nil, stereoPoints: nil, foodNotes: notes, heightSteps: heightSteps
        )
    }

    static func factors(
        path: CapturePath = .oneView, volume: VolumeResult = volume(), tilt: TiltDeviations = TiltDeviations(top: 0, oblique: nil)
    ) -> ConfidenceFactors {
        scoring.factors(path: path, scores: scores, mask: mask, volume: volume, tilt: tilt)
    }

    // MARK: Geometry factors (6.2)

    @Test func viewIsOneInTwoViewWithEveryFoodInBothPhotosThreeQuartersWithOneInOnePhotoAndNinetyHundredthsInOneView() {
        #expect(Self.factors(path: .twoView, volume: Self.volume(notes: [2: .liquidMeasured])).view == 1.00)
        #expect(Self.factors(path: .twoView, volume: Self.volume(notes: [1: .topDownOnly])).view == 0.75)
        #expect(Self.factors(path: .oneView).view == 0.90)
    }

    @Test(arguments: [MethodName.depth, .fused, .scaled])
    func aDepthMethodsScaleFollowsTheDepthCoverage(method: MethodName) {
        let scale = { (coverage: Double) in Self.factors(volume: Self.volume(chosen: method, coverage: coverage)).scale }
        #expect(scale(1) == 1.00)
        #expect(scale(0.80) == 1.00)
        #expect(scale(0.799) == 0.70)
        #expect(scale(0.50) == 0.70)
        #expect(scale(0.499) == 0.35)
        #expect(scale(0.30) == 0.35)
    }

    @Test func theOtherMethodsScalesAreFixed() {
        let scale = { (method: MethodName) in Self.factors(volume: Self.volume(chosen: method, coverage: nil)).scale }
        #expect(scale(.card) == 1.00)
        #expect(scale(.stereo) == 0.70)
        #expect(scale(.own) == 0.50)
        #expect(scale(MethodName("trial")) == 0.35)
    }

    @Test func aBlendsScaleIsTheLowestOfItsMethods() {
        let blend = MethodName("depth+own")
        let order = PathOrder(
            entries: [.blend(blend, weights: [BlendWeight(method: .depth, weight: 0.7), BlendWeight(method: .own, weight: 0.3)])],
            bounds: [:], setByUser: false
        )
        #expect(Self.factors(volume: Self.volume(chosen: blend, coverage: 0.9, order: order)).scale == 0.50)
        let depthFirst = PathOrder(
            entries: [.blend(MethodName("depth+card"), weights: [BlendWeight(method: .depth, weight: 0.5), BlendWeight(method: .card, weight: 0.5)])],
            bounds: [:], setByUser: false
        )
        #expect(Self.factors(volume: Self.volume(chosen: MethodName("depth+card"), coverage: 0.6, order: depthFirst)).scale == 0.70)
    }

    @Test func surfaceFallsWithTheResidualWhereDepthIsUsableAndIsEightyHundredthsOtherwise() {
        let surface = { (facts: SurfaceFacts) in Self.factors(volume: Self.volume(surface: facts)).surface }
        #expect(surface(SurfaceFacts(kind: .resting, source: "depth", residual: 0)) == 1)
        #expect(abs(surface(SurfaceFacts(kind: .resting, source: "depth", residual: 5)) - exp(-1)) < 1e-12)
        #expect(abs(surface(SurfaceFacts(kind: .resting, source: "depth", residual: 20)) - exp(-4)) < 1e-12)
        #expect(surface(SurfaceFacts(kind: .resting, source: "reconstruction", residual: 3)) == 0.80)
        // The surroundings standing in for the resting surface (4.3).
        #expect(abs(surface(SurfaceFacts(kind: .surrounding, source: "depth", residual: 5)) - exp(-1) * 0.8) < 1e-12)
        #expect(abs(surface(SurfaceFacts(kind: .surrounding, source: "reconstruction", residual: nil)) - 0.64) < 1e-12)
    }

    @Test func occlusionIsEightyHundredthsInOneViewFromFiveHeightSteps() {
        #expect(Self.factors(volume: Self.volume(heightSteps: 5)).occlusion == 0.80)
        #expect(Self.factors(volume: Self.volume(heightSteps: 40)).occlusion == 0.80)
        #expect(Self.factors(volume: Self.volume(heightSteps: 4)).occlusion == 1.00)
        #expect(Self.factors(path: .twoView, volume: Self.volume(heightSteps: 5)).occlusion == 1.00)
    }

    @Test func tiltIsTheCosineOfTheLargerDeviation() {
        let tilt = { (top: Double, oblique: Double?) in Self.factors(tilt: TiltDeviations(top: top, oblique: oblique)).tilt }
        #expect(tilt(0, nil) == 1)
        #expect(abs(tilt(12, nil) - cos(12 * Double.pi / 180)) < 1e-12)
        #expect(abs(tilt(3, 20) - cos(20 * Double.pi / 180)) < 1e-12)
        #expect(abs(tilt(9, 4) - cos(9 * Double.pi / 180)) < 1e-12)
    }

    @Test func geometryIsTheProductOfTheFiveAndEveryFactorIsNamedForTheRecord() {
        let factors = Self.factors(
            path: .oneView,
            volume: Self.volume(chosen: .own, coverage: nil, surface: SurfaceFacts(kind: .surrounding, source: "reconstruction", residual: 2), heightSteps: 6),
            tilt: TiltDeviations(top: 10, oblique: nil)
        )
        let expected = 0.90 * 0.50 * 0.64 * 0.80 * cos(10 * Double.pi / 180)
        #expect(abs(factors.geometry - expected) < 1e-12)
        #expect(factors.named.map(\.name) == ["segmentation", "geometry", "view", "scale", "surface", "occlusion", "tilt"])
        #expect(factors.named[1].value == factors.geometry)
    }

    @Test func tiltDeviationsAreEachPhotosDistanceFromItsTarget() {
        let top = Poses.tilted(4)
        let oblique = Poses.tilted(31)
        let deviations = TiltDeviations(top: top, oblique: oblique)
        #expect(abs(deviations.top - 4) < 1e-9)
        #expect(abs((deviations.oblique ?? 0) - 6) < 1e-9)
        #expect(TiltDeviations(top: top, oblique: nil).oblique == nil)
    }

    // MARK: Segmentation (6.2)

    @Test func segmentationIsTheMeanProbabilityOfTheAssignedClassOverListFoodPixels() {
        // Rice (scores 2 and 1 for brown rice), background, Unknown food, and water given to rice by
        // a merge although it scores highest for water.
        let classes = [Scores.rice, Scores.background, Scores.unknown, Scores.rice]
        let scores = Scores.vectors(width: 2, height: 2) { x, y in
            var vector = [Float16](repeating: 0, count: FoodList.classCount)
            switch y * 2 + x {
            case 0: (vector[Scores.rice], vector[Scores.brownRice]) = (2, 1)
            case 1: vector[Scores.background] = 4
            case 2: vector[Scores.unknown] = 4
            default: (vector[Scores.water], vector[Scores.rice]) = (3, 1)
            }
            return vector
        }
        let mask = Scores.mask(width: 2, height: 2) { x, y in classes[y * 2 + x] }
        let first = exp(2.0) / (exp(2.0) + exp(1.0) + 34)
        let last = exp(1.0) / (exp(3.0) + exp(1.0) + 34)
        let factors = Self.scoring.factors(path: .oneView, scores: scores, mask: mask, volume: Self.volume(), tilt: TiltDeviations(top: 0, oblique: nil))
        #expect(abs(factors.segmentation - (first + last) / 2) < 1e-12)
    }

    @Test func segmentationIsZeroWithNoPixelOfAListFood() {
        let scores = Scores.classes(width: 2, height: 1) { x, _ in x == 0 ? Scores.unknown : Scores.background }
        let mask = Scores.mask(width: 2, height: 1) { x, _ in x == 0 ? Scores.unknown : Scores.background }
        let factors = Self.scoring.factors(path: .oneView, scores: scores, mask: mask, volume: Self.volume(), tilt: TiltDeviations(top: 0, oblique: nil))
        #expect(factors.segmentation == 0)
    }

    // MARK: Value and tier (6.1, 6.3)

    @Test func combineIsTheGeometricMeanWithEachFactorAtLeastAHundredth() {
        #expect(abs(Confidence.combine(segmentation: 0.81, geometry: 0.64).value - 0.72) < 1e-12)
        #expect(abs(Confidence.combine(segmentation: 0, geometry: 1).value - 0.1) < 1e-12)
        #expect(abs(Confidence.combine(segmentation: 0.001, geometry: 0.004).value - 0.01) < 1e-12)
        #expect(Confidence.combine(segmentation: 1, geometry: 1).value == 1)
        #expect(Confidence.combine(segmentation: 0.81, geometry: 0.64).tier == .moderate)
    }

    @Test func theTierFromTheValue() {
        #expect(Confidence.tier(value: 1) == .high)
        #expect(Confidence.tier(value: 0.75) == .high)
        #expect(Confidence.tier(value: 0.7499) == .moderate)
        #expect(Confidence.tier(value: 0.50) == .moderate)
        #expect(Confidence.tier(value: 0.4999) == .low)
        #expect(Confidence.tier(value: 0.20) == .low)
        #expect(Confidence.tier(value: 0.1999) == .veryLow)
    }

    @Test func theTierFromABoundTimesTheTotal() {
        // A bound of 0.2: 50 g is 10 g of error.
        #expect(Confidence.tier(bound: 0.2, carbohydrate: 50) == .high)
        #expect(Confidence.tier(bound: 0.2, carbohydrate: 50.5) == .moderate)
        #expect(Confidence.tier(bound: 0.2, carbohydrate: 100) == .moderate)
        #expect(Confidence.tier(bound: 0.2, carbohydrate: 100.5) == .low)
        #expect(Confidence.tier(bound: 0.2, carbohydrate: 200) == .low)
        #expect(Confidence.tier(bound: 0.2, carbohydrate: 200.5) == .veryLow)
        #expect(Confidence.tier(bound: 0.2, carbohydrate: 0) == .high)
    }

    @Test func theBoundIsReadForThePathAndTheChosenEntryAndKept() {
        let shipped = EstimateOrder.load(EstimateOrderTests.example, log: LogLines().log)
        let methods = EstimateOrder.tableMethods
        let oneView = shipped.order(for: .oneView, userOrder: nil, methods: methods)

        // `depth` has a bound on 1-view: 0.18 × 60 g = 10.8 g.
        let bounded = Confidence.tier(chosen: .depth, order: oneView, carbohydrate: 60, value: 0.1)
        #expect(bounded.tier == .moderate && bounded.bound == 0.18)

        // A bounded entry with no total gives no tier, and keeps its bound.
        let noTotal = Confidence.tier(chosen: .depth, order: oneView, carbohydrate: nil, value: 0.9)
        #expect(noTotal.tier == nil && noTotal.bound == 0.18)

        // The blend has no bound; nor has 2-view, whose order the file does not ship.
        let blend = Confidence.tier(chosen: MethodName("depth+fused"), order: oneView, carbohydrate: 60, value: 0.9)
        #expect(blend.tier == .high && blend.bound == nil)
        let twoView = shipped.order(for: .twoView, userOrder: nil, methods: methods)
        let unbounded = Confidence.tier(chosen: .depth, order: twoView, carbohydrate: 60, value: 0.3)
        #expect(unbounded.tier == .low && unbounded.bound == nil)
    }
}
