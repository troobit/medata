import Foundation
import Testing
@testable import Estimation

/// `MealState`: the fold of an estimate and its corrections (estimation design, Meal state and corrections).
struct MealStateTests {
    private let database: FoodDatabase
    /// Rice 100 cm³ (73 g, 22.703 g carbohydrate), chicken 50 cm³ (45 g, none), and 90 cm³ of `Unknown food`.
    private let estimate: Estimate

    init() throws {
        var database = try Fixtures.foodDatabase()
        // Pasta is calibrated for `depth`, so a change to it shows the chosen food's factor in use.
        let pasta = try #require(database.foods.firstIndex { $0.id == "pasta" })
        database.foods[pasta].calibration["depth"] = CalibrationFactor(factor: 1.5, status: .calibrated, deviceVerified: true)
        self.database = database
        estimate = TestMeal.estimate([
            TestMeal.food(1, "white_rice", volume: 100, in: database),
            TestMeal.food(2, "chicken", volume: 50, in: database),
            TestMeal.food(3, nil, volume: 90, in: database),
        ], in: database)
    }

    private func state(_ changes: Change..., of estimate: Estimate? = nil) -> MealState {
        MealState(estimate: estimate ?? self.estimate, corrections: changes.map { Correction(change: $0) }, database: database)
    }

    private func near(_ value: Double?, _ expected: Double) -> Bool {
        value.map { abs($0 - expected) < 1e-9 } ?? false
    }

    private func remote(_ way: RemoteWay, _ foods: [RemoteFood], added: [RemoteFood] = []) -> Change {
        .remote(RemoteApplication(way: way, tag: "sonnet5.5", foods: foods, added: added))
    }

    // MARK: the estimate with no corrections

    @Test func theEstimatesRowsAndTotals() {
        let state = state()
        #expect(state.rows.map(\.number) == [1, 2, 3])
        #expect(state.rows.map(\.name) == ["White rice", "Chicken", "Unknown food"])
        #expect(near(state.amount(of: state.rows[0]), 73))
        #expect(near(state.carbohydrate(of: state.rows[0]), 22.703))
        #expect(state.rows[2].current.amountAtAll == nil)
        #expect(state.rows[2].volume == 90)
        #expect(state.carbohydrate(of: state.rows[2]) == nil)
        #expect(near(state.totals.carbohydrate, 22.703))
        #expect(near(state.totals.plateMass, 118))
        #expect(near(state.totals.fat, 73 * 0.004 + 45 * 0.022))
        #expect(near(state.estimatedTotal, 22.703))
        #expect(!state.corrected)
        #expect(state.modelTag == nil)
        #expect(state.rows.allSatisfy { state.caption(of: $0) == MealState.Caption(estimatedGrams: nil, added: false, tag: nil) })
    }

    @Test func totalsAreEachAbsentWhenNoRowHasTheValue() {
        let unknownOnly = TestMeal.estimate([TestMeal.food(1, nil, volume: 90, in: database)], in: database)
        let state = state(of: unknownOnly)
        #expect(state.totals == Totals())
        #expect(state.estimatedTotal == nil)
        #expect(unknownOnly.totals == Totals())
    }

    // MARK: food

    @Test func aListedFoodGivesTheAmountFromTheMeasuredVolumeItsFactorAndItsDensity() {
        let state = state(.food(row: 1, to: .listed("pasta"), from: .shortlist(position: 0, heading: .suggested)))
        let row = state.rows[0]
        #expect(row.name == "Pasta")
        #expect(row.food == "pasta")
        // 100 cm³ × 1.5 × 0.58 g/cm³.
        #expect(near(state.amount(of: row), 87))
        #expect(near(state.carbohydrate(of: row), 87 * 0.329))
        #expect(near(state.fat(of: row), 87 * 0.004))
        #expect(row.setBy == .user)
        #expect(state.corrected)
        #expect(state.caption(of: row).estimatedGrams == 73)
    }

    @Test func aListedFoodKeepsAnAmountTheUserSetWithItsCarbohydrateFollowingTheFood() {
        let state = state(.amount(row: 1, grams: 120), .food(row: 1, to: .listed("pasta"), from: .allFoods))
        #expect(near(state.amount(of: state.rows[0]), 120))
        #expect(near(state.carbohydrate(of: state.rows[0]), 120 * 0.329))
    }

    @Test func choosingAFoodForUnknownFoodGivesItAnAmountAndNutrients() {
        let state = state(.food(row: 3, to: .listed("boiled_potato"), from: .allFoods))
        let row = state.rows[2]
        #expect(near(state.amount(of: row), 90 * 0.59))
        #expect(near(state.carbohydrate(of: row), 90 * 0.59 * 0.175))
        #expect(near(state.totals.carbohydrate, 22.703 + 90 * 0.59 * 0.175))
    }

    /// 10.5: any food in the database can be chosen, not the food list's alone.
    @Test func aFurtherFoodGivesItsNameDensityAndCompositionLikeAnyOther() throws {
        let naan = try #require(database.food("cofid_11_973"))
        let state = state(.food(row: 1, to: .listed(naan.id), from: .allFoods), .food(row: 3, to: .listed(naan.id), from: .allFoods))
        for (row, volume) in [(state.rows[0], 100.0), (state.rows[2], 90)] {
            #expect(row.name == "Bread, naan, retail")
            #expect(row.food == "cofid_11_973")
            #expect(near(state.amount(of: row), volume * 0.574))
            #expect(near(state.carbohydrate(of: row), volume * 0.574 * 0.502))
            #expect(near(state.fat(of: row), volume * 0.574 * 0.073))
            #expect(row.step(in: database) == 10)
        }
        #expect(MealState.startingGrams(of: naan) == 100)
    }

    @Test func aNamedFoodChangesTheNameAndLeavesTheRestAsItWas() {
        let state = state(.food(row: 1, to: .named("Risotto"), from: .allFoods), .food(row: 3, to: .named("Dal"), from: .allFoods))
        #expect(state.rows[0].name == "Risotto")
        #expect(state.rows[0].food == "white_rice")
        #expect(near(state.amount(of: state.rows[0]), 73))
        #expect(near(state.carbohydrate(of: state.rows[0]), 22.703))
        #expect(state.rows[2].name == "Dal")
        #expect(state.rows[2].current.amountAtAll == nil)
        #expect(state.carbohydrate(of: state.rows[2]) == nil)
        #expect(state.corrected)
    }

    @Test func aChangeOfFoodUnderABlendTakesTheWeightedMeanOfItsMethodsCalibratedVolumes() {
        let blend = MethodName("depth+fused")
        let order = PathOrder(entries: [.blend(blend, weights: [.depth: 1, .fused: 3])])
        let estimate = TestMeal.estimate(
            [TestMeal.food(1, "white_rice", volumes: [(.depth, 100), (.fused, 120)], chosen: blend, order: order, in: database)],
            chosen: blend, order: order, in: database
        )
        #expect(near(state(of: estimate).amount(of: state(of: estimate).rows[0]), 115 * 0.73))
        // Pasta's factor is 1.5 for `depth` and 1 for `fused`.
        let changed = state(.food(row: 1, to: .listed("pasta"), from: .allFoods), of: estimate)
        #expect(near(changed.amount(of: changed.rows[0]), (150 + 3 * 120) / 4 * 0.58))
    }

    // MARK: amount

    @Test func anAmountIsClampedToTheEditorsRange() {
        #expect(near(state(.amount(row: 1, grams: -5)).amount(of: state(.amount(row: 1, grams: -5)).rows[0]), 0))
        let high = state(.amount(row: 1, grams: 12_000))
        #expect(near(high.amount(of: high.rows[0]), 9999))
        let set = state(.amount(row: 1, grams: 146))
        #expect(near(set.carbohydrate(of: set.rows[0]), 45.406))
        #expect(set.rows[0].amountIsUsers)
        #expect(set.caption(of: set.rows[0]).estimatedGrams == 73)
        #expect(set.corrected)
    }

    @Test func aRowWithNoAmountTakesNone() {
        let state = state(.amount(row: 3, grams: 50))
        #expect(state.rows[2].current.amountAtAll == nil)
        #expect(!state.corrected)
    }

    // MARK: remove, restore, keep

    @Test func aRemovedRowIsOutsideTheTotalsAndRestoringReturnsThem() {
        let removed = state(.remove(row: 1))
        #expect(removed.rows[0].removed)
        #expect(removed.rows.count == 3)
        #expect(removed.totals.carbohydrate == 0)
        #expect(near(removed.totals.plateMass, 45))
        #expect(removed.corrected)
        // Chicken has a carbohydrate value, of none, so the total is 0 and not absent; with it gone too there is no total.
        #expect(state(.remove(row: 1), .remove(row: 2)).totals == Totals())

        let restored = state(.remove(row: 1), .restore(row: 1))
        #expect(restored.totals == state().totals)
        #expect(!restored.corrected)
    }

    @Test func keepEstimateReturnsTheRowAndTheCorrectionsStayInTheList() async throws {
        let changes: [Change] = [.food(row: 1, to: .listed("pasta"), from: .allFoods), .amount(row: 1, grams: 200), .keepEstimate(row: 1)]
        let kept = state(changes[0], changes[1], changes[2])
        #expect(kept.rows[0] == state().rows[0])
        #expect(kept.totals == state().totals)
        #expect(!kept.corrected)

        let editor = await MealEditor(estimate: estimate, database: database)
        for change in changes { try await editor.apply(Correction(change: change)) }
        #expect(await editor.corrections.map(\.change) == changes)
        #expect(await editor.state == kept)
    }

    // MARK: add

    @Test func anAddedFoodJoinsAfterEveryRowAtTheGramsGiven() throws {
        let rice = try #require(database.food("white_rice"))
        let milk = try #require(database.food("milk"))
        #expect(MealState.startingGrams(of: rice) == 50)
        #expect(MealState.startingGrams(of: milk) == 100)
        #expect(state().nextRowNumber == 4)

        let state = state(.add(row: 4, food: "pasta", grams: 50))
        let row = try #require(state.rows.last)
        #expect(state.rows.map(\.number) == [1, 2, 3, 4])
        #expect(row.name == "Pasta")
        #expect(row.added)
        #expect(row.estimated == nil)
        #expect(near(state.amount(of: row), 50))
        #expect(near(state.carbohydrate(of: row), 16.45))
        #expect(state.caption(of: row) == MealState.Caption(estimatedGrams: nil, added: true, tag: nil))
        #expect(near(state.totals.carbohydrate, 22.703 + 16.45))
        #expect(state.corrected)
        #expect(!self.state(.add(row: 4, food: "pasta", grams: 50), .remove(row: 4)).corrected)
    }

    // MARK: portion

    @Test func theFractionReplacesAndNeverCompounds() {
        let half = state(.portion(.half))
        #expect(near(half.amount(of: half.rows[0]), 36.5))
        #expect(near(half.totals.carbohydrate, 11.3515))
        #expect(half.fraction == .half)
        #expect(half.corrected)
        #expect(half.caption(of: half.rows[0]).estimatedGrams == 73)

        let quarter = state(.portion(.half), .portion(.quarter))
        #expect(near(quarter.amount(of: quarter.rows[0]), 18.25))
        let all = state(.portion(.half), .portion(.all))
        #expect(all.totals == state().totals)
        #expect(!all.corrected)
    }

    @Test func anAmountSetUnderAFractionShowsAsSet() {
        let state = state(.portion(.half), .amount(row: 1, grams: 60), .add(row: 4, food: "pasta", grams: 50))
        #expect(near(state.amount(of: state.rows[0]), 60))
        #expect(near(state.amount(of: state.rows[1]), 22.5))
        #expect(near(state.amount(of: state.rows[3]), 50))
    }

    // MARK: remote

    @Test func aWholeAnswerSetsEachNumberedRowAndAddsTheFurtherFoods() throws {
        let outline = [PixelPoint(x: 0.1, y: 0.1), PixelPoint(x: 0.2, y: 0.1), PixelPoint(x: 0.2, y: 0.2)]
        let state = state(remote(
            .whole,
            [
                RemoteFood(number: 1, name: "Egg fried rice", closest: "white_rice", grams: 150, carbohydrate: 45),
                RemoteFood(number: 3, name: "Chutney", closest: nil, grams: 20, carbohydrate: 8),
            ],
            added: [RemoteFood(number: nil, name: "Naan", closest: "white_bread", grams: 60, carbohydrate: 30, outline: outline)]
        ))
        let rice = state.rows[0]
        #expect(rice.name == "Egg fried rice")
        #expect(near(state.amount(of: rice), 150))
        #expect(near(state.carbohydrate(of: rice), 45))
        // Fat per gram is the closest food's; with no closest food there is none.
        #expect(near(state.fat(of: rice), 150 * 0.004))
        #expect(rice.setBy == .model(tag: "sonnet5.5"))
        // Its amount steps by its closest food's serving, and by 10 g with none.
        #expect(rice.step(in: database) == 50)
        #expect(state.rows[2].step(in: database) == 10)
        #expect(near(state.carbohydrate(of: state.rows[2]), 8))
        #expect(state.fat(of: state.rows[2]) == nil)
        // Chicken was not answered and stays as estimated.
        #expect(state.rows[1] == self.state().rows[1])

        let naan = try #require(state.rows.last)
        #expect(naan.number == 4)
        #expect(naan.added)
        #expect(naan.outline == outline)
        #expect(near(state.carbohydrate(of: naan), 30))
        #expect(near(state.totals.carbohydrate, 45 + 8 + 30))

        #expect(state.modelTag == "sonnet5.5")
        #expect(!state.corrected)
        #expect(state.caption(of: rice) == MealState.Caption(estimatedGrams: 73, added: false, tag: "sonnet5.5"))
        #expect(state.caption(of: state.rows[1]).tag == nil)
        #expect(state.caption(of: naan) == MealState.Caption(estimatedGrams: nil, added: true, tag: "sonnet5.5"))
    }

    @Test func aNamedAnswerSetsTheClosestFoodByTheRuleOfAChangeOfFoodAndAddsNoRow() {
        let state = state(remote(
            .named,
            [
                RemoteFood(number: 1, name: "Penne", closest: "pasta", grams: 500, carbohydrate: 400),
                RemoteFood(number: 2, name: "Tofu", closest: nil, grams: 80, carbohydrate: 2),
            ],
            added: [RemoteFood(number: nil, name: "Naan", closest: "white_bread", grams: 60, carbohydrate: 30)]
        ))
        #expect(state.rows.count == 3)
        #expect(state.rows[0].name == "Pasta")
        #expect(near(state.amount(of: state.rows[0]), 87))
        #expect(near(state.carbohydrate(of: state.rows[0]), 87 * 0.329))
        #expect(state.rows[0].setBy == .model(tag: "sonnet5.5"))
        #expect(state.rows[1] == self.state().rows[1])
        #expect(state.modelTag == "sonnet5.5")
    }

    @Test func aRowTheUserHasSinceChangedOrRevertedCarriesNoTag() {
        let answer = remote(.whole, [
            RemoteFood(number: 1, name: "Egg fried rice", closest: "white_rice", grams: 150, carbohydrate: 45),
            RemoteFood(number: 2, name: "Tofu", closest: nil, grams: 80, carbohydrate: 2),
        ])
        let changed = state(answer, .amount(row: 1, grams: 160))
        #expect(changed.caption(of: changed.rows[0]).tag == nil)
        #expect(changed.modelTag == "sonnet5.5")       // the tofu row is still the model's
        #expect(changed.corrected)

        let reverted = state(answer, .keepEstimate(row: 1), .keepEstimate(row: 2))
        #expect(reverted.modelTag == nil)
        #expect(!reverted.corrected)
        #expect(reverted.totals == state().totals)
        #expect(reverted.rows[0].name == "White rice")
    }

    @Test func anAnswerEqualToTheOnDeviceRowCarriesNoTag() {
        // The same name, and grams and carbohydrate that round to the on-device row's 73 g and 23 g.
        let same = state(remote(.whole, [RemoteFood(number: 1, name: "White rice", closest: "white_rice", grams: 73.4, carbohydrate: 23.1)]))
        #expect(same.modelTag == nil)
        #expect(same.caption(of: same.rows[0]).tag == nil)
        let carbohydrateDiffers = state(remote(.whole, [RemoteFood(number: 1, name: "White rice", closest: "white_rice", grams: 73, carbohydrate: 30)]))
        #expect(carbohydrateDiffers.modelTag == "sonnet5.5")
    }

    @Test func removingAFoodAModelAddedIsACorrectionAndRemovingOneTheUserAddedIsNot() {
        let outline = [PixelPoint(x: 0.1, y: 0.1), PixelPoint(x: 0.2, y: 0.1), PixelPoint(x: 0.2, y: 0.2)]
        let naan = RemoteFood(number: nil, name: "Naan", closest: "white_bread", grams: 60, carbohydrate: 30, outline: outline)
        let answer = remote(.whole, [], added: [naan])
        #expect(!state(answer).corrected)
        #expect(state(answer, .remove(row: 4)).corrected)
        #expect(!state(answer, .remove(row: 4), .restore(row: 4)).corrected)
        #expect(!state(.add(row: 4, food: "cereal", grams: 40), .remove(row: 4)).corrected)
    }

    @Test func anAmountTheUserSetStaysACorrectionWhenANamedAnswerNamesTheFood() {
        let named = remote(.named, [RemoteFood(number: 1, name: "Penne", closest: "pasta", grams: 500, carbohydrate: 400)])
        let state = state(.amount(row: 1, grams: 123), named)
        #expect(state.rows[0].name == "Pasta")
        #expect(near(state.amount(of: state.rows[0]), 123))
        #expect(state.corrected)
        // An amount set back to the estimate's grams is no correction in effect.
        #expect(!self.state(.amount(row: 1, grams: 73), named).corrected)
    }

    @Test func plateMassIsOverTheFoodsTheTotalCounts() {
        // A food a model made with 0 g has no carbohydrate per gram, so neither figure counts it (5.7).
        let empty = EstimatedFood(number: 1, answer: RemoteFood(number: nil, name: "Water", closest: nil, grams: 0, carbohydrate: 0), database: database)
        #expect(state(of: TestMeal.estimate([empty], in: database)).totals == Totals())
        let rice = TestMeal.food(2, "white_rice", volume: 100, in: database)
        let both = state(of: TestMeal.estimate([empty, rice], in: database))
        #expect(near(both.totals.plateMass, 73))
        #expect(near(both.totals.carbohydrate, 22.703))
    }

    // MARK: properties

    @Test func aChangeThenItsOppositeRestoresTheTotals() {
        let before = state().totals
        #expect(state(.remove(row: 2), .restore(row: 2)).totals == before)
        #expect(state(.portion(.threeQuarters), .portion(.all)).totals == before)
        #expect(state(.food(row: 1, to: .listed("pasta"), from: .allFoods), .keepEstimate(row: 1)).totals == before)
        #expect(state(.amount(row: 1, grams: 83), .amount(row: 1, grams: 73)).totals.carbohydrate.map { abs($0 - 22.703) < 1e-9 } == true)
        #expect(state(.add(row: 4, food: "apple", grams: 80), .remove(row: 4)).totals == before)
    }

    @Test func seededRandomCorrectionsNeverChangeTheEstimateOrGiveAnAmountBelowZero() {
        let keys = database.foods.map(\.id)
        for seed in UInt64(1)...40 {
            var random = SeededRandom(seed: seed)
            var corrections: [Correction] = []
            for _ in 0..<60 {
                let row = Int.random(in: 0...6, using: &random)
                let change: Change = switch Int.random(in: 0...8, using: &random) {
                case 0: .food(row: row, to: .listed(keys.randomElement(using: &random) ?? "pasta"), from: .allFoods)
                case 1: .food(row: row, to: .named("Something"), from: .allFoods)
                case 2: .amount(row: row, grams: Double.random(in: -500...12_000, using: &random))
                case 3: .remove(row: row)
                case 4: .restore(row: row)
                case 5: .keepEstimate(row: row)
                case 6: .add(row: row, food: keys.randomElement(using: &random) ?? "pasta", grams: Double.random(in: -50...400, using: &random))
                case 7: .portion(Fraction.allCases.randomElement(using: &random) ?? .all)
                default: .remote(RemoteApplication(
                    way: Bool.random(using: &random) ? .whole : .named, tag: "tag",
                    foods: [RemoteFood(number: row, name: "Dish", closest: Bool.random(using: &random) ? keys.randomElement(using: &random) : nil, grams: Double.random(in: 0...900, using: &random), carbohydrate: 0)]
                ))
                }
                corrections.append(Correction(change: change))
                let state = MealState(estimate: estimate, corrections: corrections, database: database)
                #expect(state.estimate == estimate)
                #expect(state.estimatedTotal.map { abs($0 - 22.703) < 1e-9 } == true)
                #expect(state.rows.prefix(3).map(\.estimated) == self.state().rows.map(\.estimated))
                for row in state.rows {
                    #expect((state.amount(of: row) ?? 0) >= 0)
                    #expect((state.carbohydrate(of: row) ?? 0) >= 0)
                }
                #expect((state.totals.carbohydrate ?? 0) >= 0)
            }
        }
    }

    @Test func correctionsRoundTripThroughCodable() throws {
        let changes: [Change] = [
            .food(row: 1, to: .listed("pasta"), from: .shortlist(position: 2, heading: .recent)), .food(row: 1, to: .named("Dal"), from: .allFoods),
            .amount(row: 1, grams: 12), .remove(row: 1), .restore(row: 1), .keepEstimate(row: 1), .add(row: 4, food: "apple", grams: 80),
            .portion(.half), remote(.whole, [RemoteFood(number: 1, name: "Rice", closest: nil, grams: 1, carbohydrate: 1)]),
        ]
        let corrections = changes.map { Correction(author: .model(identifier: "claude-sonnet-5-5"), change: $0) }
        #expect(try JSONDecoder().decode([Correction].self, from: JSONEncoder().encode(corrections)) == corrections)
    }
}

extension SeededRandom: RandomNumberGenerator {}
