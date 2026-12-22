import Foundation
import Testing
@testable import Estimation

/// The signals of the review and meal detail (7.5, Q23).
struct SignalsTests {
    static let verified = CalibrationFactor(factor: 1.1, status: .calibrated, deviceVerified: true)
    static let unverified = CalibrationFactor(factor: 1.1, status: .calibrated, deviceVerified: false)
    static let uncalibrated = CalibrationFactor(factor: 1, status: .uncalibrated, deviceVerified: false)

    static func signals(_ estimate: Estimate, _ changes: Change..., database: FoodDatabase = Estimates.database) -> [Signal] {
        Signals.of(MealState(estimate: estimate, corrections: changes.map(Estimates.user), database: database))
    }

    /// Rice and chicken, with these factors for `depth` and `own`.
    static func calibrated(rice: [String: CalibrationFactor], chicken: [String: CalibrationFactor]) -> FoodDatabase {
        Estimates.calibrating("chicken", chicken, in: Estimates.calibrating("white_rice", rice))
    }

    static func riceAndChicken(_ database: FoodDatabase, chosen: MethodName = .depth, order: PathOrder = .default) -> Estimate {
        Estimates.make([(Scores.rice, 200), (Scores.chicken, 100)], chosen: chosen, order: order, database: database)
    }

    @Test func calibrationIsFullSoftenedOrNoneOnTheChosenMethodsFactors() {
        let none = Self.calibrated(rice: ["depth": Self.verified], chicken: ["depth": Self.verified])
        #expect(Self.signals(Self.riceAndChicken(none)) == [])

        let softened = Self.calibrated(rice: ["depth": Self.verified], chicken: ["depth": Self.unverified])
        #expect(Self.signals(Self.riceAndChicken(softened)) == [.calibrationUnverified])

        let marked = Self.calibrated(rice: ["depth": Self.uncalibrated], chicken: ["depth": Self.unverified])
        #expect(Self.signals(Self.riceAndChicken(marked)) == [.uncalibrated])

        // No factor for the chosen method counts as uncalibrated, whatever another method has.
        let missing = Self.calibrated(rice: ["own": Self.verified], chicken: ["depth": Self.verified])
        #expect(Self.signals(Self.riceAndChicken(missing)) == [.uncalibrated])
        #expect(Self.signals(Self.riceAndChicken(missing, chosen: .own)) == [.uncalibrated])
        let own = Self.calibrated(rice: ["own": Self.verified], chicken: ["own": Self.verified])
        #expect(Self.signals(Self.riceAndChicken(own, chosen: .own)) == [])
    }

    @Test func aBlendIsJudgedOnEveryMethodItNames() {
        let blend = MethodName("depth+own")
        let order = PathOrder(
            entries: [.blend(blend, weights: [BlendWeight(method: .depth, weight: 0.5), BlendWeight(method: .own, weight: 0.5)])],
            bounds: [:], setByUser: false
        )
        let both = Self.calibrated(rice: ["depth": Self.verified, "own": Self.verified], chicken: ["depth": Self.verified, "own": Self.verified])
        #expect(Self.signals(Self.riceAndChicken(both, chosen: blend, order: order)) == [])
        let ownUnverified = Self.calibrated(
            rice: ["depth": Self.verified, "own": Self.unverified], chicken: ["depth": Self.verified, "own": Self.verified]
        )
        #expect(Self.signals(Self.riceAndChicken(ownUnverified, chosen: blend, order: order)) == [.calibrationUnverified])
        let ownMissing = Self.calibrated(rice: ["depth": Self.verified], chicken: ["depth": Self.verified, "own": Self.verified])
        #expect(Self.signals(Self.riceAndChicken(ownMissing, chosen: blend, order: order)) == [.uncalibrated])
    }

    @Test func liquidsAndUnknownFoodAreNotCounted() {
        let estimate = Estimates.make([(Scores.water, 300), (Scores.unknown, 50)], notes: [1: .liquidMeasured])
        #expect(!Self.signals(estimate).contains(.uncalibrated))
    }

    @Test func calibrationIsNeverOnAStubMealOrOneMadeWithoutMeasurements() {
        let stub = ModelRun(role: .segmenter, identity: ModelIdentity(source: .stub, version: "stub-1"))
        let estimate = Estimates.make([(Scores.rice, 200)], models: [Estimates.bundled, stub])
        #expect(estimate.stub)
        #expect(Self.signals(estimate) == [])

        var degraded = Estimates.make([(Scores.rice, 200)])
        degraded.degraded = .measurements
        #expect(Self.signals(degraded) == [.madeWithoutMeasurements])
    }

    @Test func liquidSignalsFollowTheLiquidNotes() {
        #expect(Self.signals(Estimates.make([(Scores.water, 300)], notes: [1: .liquidMeasured])).contains(.liquidOverEstimate))
        #expect(Self.signals(Estimates.make([(Scores.water, nil)], notes: [1: .liquidLeftOut])).contains(.liquidNotEstimated))
        let unsupported = Estimates.make([(Scores.rice, 200)], unsupportedLiquid: true)
        #expect(Self.signals(unsupported).contains(.liquidNotEstimated))
        #expect(!Self.signals(unsupported).contains(.liquidOverEstimate))
    }

    @Test func anUnknownRegionShowsUntilItIsGivenAFoodOrRemoved() {
        let estimate = Estimates.make([(Scores.rice, 200), (Scores.unknown, 50)])
        #expect(Self.signals(estimate).contains(.unknownRegion))
        #expect(Self.signals(estimate, .food(row: 2, to: .named("Gravy"), from: .allFoods)).contains(.unknownRegion))
        #expect(!Self.signals(estimate, .food(row: 2, to: .listed("pasta"), from: .allFoods)).contains(.unknownRegion))
        #expect(!Self.signals(estimate, .remove(row: 2)).contains(.unknownRegion))
        #expect(Self.signals(estimate, .remove(row: 2), .restore(row: 2)).contains(.unknownRegion))
    }

    @Test func everySignalThatHoldsShowsInTheTablesOrder() {
        var estimate = Estimates.make(
            [(Scores.rice, 200), (Scores.water, 300), (Scores.milk, nil), (Scores.unknown, 50)],
            notes: [2: .liquidMeasured, 3: .liquidLeftOut]
        )
        #expect(Self.signals(estimate) == [.uncalibrated, .liquidOverEstimate, .liquidNotEstimated, .unknownRegion])
        estimate.degraded = .measurements
        #expect(Self.signals(estimate) == [.liquidOverEstimate, .liquidNotEstimated, .unknownRegion, .madeWithoutMeasurements])
    }
}
