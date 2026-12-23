import Foundation
import Testing
@testable import Estimation

/// The signals of the second table of section 7, and `Estimate.total(by:)`.
struct SignalsTests {
    private var database: FoodDatabase

    init() throws {
        database = try Fixtures.foodDatabase()
    }

    private mutating func calibrate(_ key: String, _ method: MethodName, _ status: CalibrationStatus = .calibrated, verified: Bool = true, factor: Double = 1.2) throws {
        let index = try #require(database.foods.firstIndex { $0.id == key })
        database.foods[index].calibration[method.rawValue] = CalibrationFactor(factor: factor, status: status, deviceVerified: verified)
    }

    private func signals(_ estimate: Estimate, _ changes: Change...) -> [Signal] {
        Signals.of(MealState(estimate: estimate, corrections: changes.map { Correction(change: $0) }, database: database))
    }

    /// Rice and chicken by `depth`, with milk, which has no factor to count.
    private func meal() -> Estimate {
        TestMeal.estimate([
            TestMeal.food(1, "white_rice", volume: 100, in: database), TestMeal.food(2, "chicken", volume: 50, in: database),
            TestMeal.food(3, "milk", volume: 200, in: database),
        ], in: database)
    }

    @Test mutating func calibrationIsFullSoftenedOrNoneOnTheChosenMethodsFactors() throws {
        // No factor for either solid food.
        #expect(signals(meal()) == [.calibrationFull])

        try calibrate("white_rice", .depth)
        #expect(signals(meal()) == [.calibrationFull])                 // chicken still has none

        try calibrate("chicken", .depth, .uncalibrated)
        #expect(signals(meal()) == [.calibrationFull])

        try calibrate("chicken", .depth, verified: false)
        #expect(signals(meal()) == [.calibrationSoftened])

        try calibrate("chicken", .depth)
        #expect(signals(meal()).isEmpty)

        // A factor for another method does not count for the chosen one.
        var other = meal()
        other.chosenMethod = .own
        #expect(signals(other) == [.calibrationFull])
    }

    @Test mutating func calibrationOfABlendIsJudgedOnEveryMethodItNames() throws {
        let blend = MethodName("depth+fused")
        let order = PathOrder(entries: [.blend(blend, weights: [.depth: 0.5, .fused: 0.5])])
        func meal() -> Estimate {
            TestMeal.estimate(
                [TestMeal.food(1, "white_rice", volumes: [(.depth, 100), (.fused, 110)], chosen: blend, order: order, in: database)],
                chosen: blend, order: order, in: database
            )
        }
        try calibrate("white_rice", .depth)
        #expect(signals(meal()) == [.calibrationFull])
        try calibrate("white_rice", .fused, verified: false)
        #expect(signals(meal()) == [.calibrationSoftened])
        try calibrate("white_rice", .fused)
        #expect(signals(meal()).isEmpty)
    }

    @Test func calibrationIsNeverOnAStubMealOrAMealMadeWithoutMeasurements() {
        var stub = meal()
        stub.stub = true
        #expect(signals(stub).isEmpty)

        var degraded = meal()
        degraded.degraded = .measurements
        degraded.chosenMethod = nil
        #expect(signals(degraded) == [.withoutMeasurements])
    }

    @Test func theLiquidAndUnknownSignalsInTheTablesOrder() {
        var estimate = TestMeal.estimate([
            TestMeal.food(1, "white_rice", volume: 100, in: database), TestMeal.food(2, "milk", volume: 200, note: .liquidMeasured, in: database),
            TestMeal.food(3, "soup", volume: nil, note: .liquidLeftOut, in: database), TestMeal.food(4, nil, volume: 90, in: database),
        ], in: database)
        #expect(signals(estimate) == [.calibrationFull, .liquidOverEstimate, .liquidNotEstimated, .unknownRegion])

        // The unknown region holds until the row is given a food or removed.
        #expect(!signals(estimate, .remove(row: 4)).contains(.unknownRegion))
        #expect(!signals(estimate, .food(row: 4, to: .listed("apple"), from: .allFoods)).contains(.unknownRegion))
        #expect(signals(estimate, .remove(row: 4), .restore(row: 4)).contains(.unknownRegion))

        estimate.foods.remove(at: 2)
        #expect(!signals(estimate).contains(.liquidNotEstimated))
        estimate.unsupportedLiquid = true
        #expect(signals(estimate).contains(.liquidNotEstimated))
    }

    @Test mutating func theTotalByAnyOneMethodUsesTheRecordedFactorsDensitiesAndCompositions() throws {
        try calibrate("white_rice", .depth, factor: 1.2)
        let blend = MethodName("depth+own")
        let order = PathOrder(entries: [.method(.depth), .blend(blend, weights: [.depth: 1, .own: 1])])
        let estimate = TestMeal.estimate([
            TestMeal.food(1, "white_rice", volumes: [(.depth, 100), (.own, 200)], order: order, in: database),
            TestMeal.food(2, "apple", volumes: [(.depth, 50), (.own, nil)], order: order, in: database),
            TestMeal.food(3, nil, volumes: [(.depth, 90), (.own, 90)], order: order, in: database),
        ], order: order, in: database)

        let rice = 0.73 * 0.311, apple = 0.55 * 0.116
        func near(_ value: Double?, _ expected: Double) -> Bool { value.map { abs($0 - expected) < 1e-9 } ?? false }
        #expect(near(estimate.total(by: .depth), 120 * rice + 50 * apple))
        #expect(near(estimate.total(by: .depth), try #require(estimate.totals.carbohydrate)))
        // `own` gave the apple no volume; rice has no factor for it.
        #expect(near(estimate.total(by: .own), 200 * rice))
        // The blend needs every method, so the apple is out of it too.
        #expect(near(estimate.total(by: blend), (120 + 200) / 2 * rice))
        #expect(estimate.total(by: .card) == nil)

        // A later database changes nothing: the factors are the meal's own.
        try calibrate("white_rice", .depth, factor: 3)
        #expect(near(estimate.total(by: .depth), 120 * rice + 50 * apple))
    }
}
