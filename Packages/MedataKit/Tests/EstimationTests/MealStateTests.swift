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

    // MARK: rounding and sums, which a looked-up food shares (lookup 2.5)

    @Test func gramsAreRoundedToTheNearestWholeNumberAndAHalfUp() {
        #expect(MealState.whole(0.49) == 0)
        #expect(MealState.whole(0.5) == 1)
        #expect(MealState.whole(37.5) == 38)
        #expect(MealState.whole(38.24) == 38)
    }

    @Test func aSumIsOfTheUnroundedValuesThereAre() {
        #expect(MealState.sum([0.4, 0.4]).map(MealState.whole) == 1)
        #expect(MealState.sum([nil, 2]) == 2)
        #expect(MealState.sum([0, nil]) == 0)
        #expect(MealState.sum([nil, nil]) == nil)
        #expect(MealState.sum([]) == nil)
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
        #expect(state.shown.allSatisfy { state.caption(of: $0) == MealState.Caption(estimatedGrams: nil, added: false, tag: nil) })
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
        #expect(state.caption(of: state.shown[0]).estimatedGrams == 73)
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
        #expect(set.caption(of: set.shown[0]).estimatedGrams == 73)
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
        for change in changes { try await editor.apply([Correction(change: change)]) }
        #expect(await editor.corrections.map(\.change) == changes)
        #expect(await editor.state == kept)
    }

    // MARK: add

    @Test func anAddedFoodJoinsAfterEveryRowAtTheGramsGiven() throws {
        let rice = try #require(database.food("white_rice"))
        let water = try #require(database.food("water"))
        #expect(MealState.startingGrams(of: rice) == 50)
        #expect(MealState.startingGrams(of: water) == 100)
        #expect(state().nextRowNumber == 4)

        let state = state(.add(row: 4, food: "pasta", grams: 50))
        let row = try #require(state.rows.last)
        #expect(state.rows.map(\.number) == [1, 2, 3, 4])
        #expect(row.name == "Pasta")
        #expect(row.added)
        #expect(row.estimated == nil)
        #expect(near(state.amount(of: row), 50))
        #expect(near(state.carbohydrate(of: row), 16.45))
        #expect(state.caption(of: state.shown[3]) == MealState.Caption(estimatedGrams: nil, added: true, tag: nil))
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
        #expect(half.caption(of: half.shown[0]).estimatedGrams == 73)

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
        #expect(state.caption(of: state.shown[0]) == MealState.Caption(estimatedGrams: 73, added: false, tag: "sonnet5.5"))
        #expect(state.caption(of: state.shown[1]).tag == nil)
        #expect(state.caption(of: state.shown[3]) == MealState.Caption(estimatedGrams: nil, added: true, tag: "sonnet5.5"))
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
        #expect(changed.caption(of: changed.shown[0]).tag == nil)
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
        #expect(same.caption(of: same.shown[0]).tag == nil)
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

    // MARK: rows of one food

    private func potato(_ row: Int) -> Change { .food(row: row, to: .listed("boiled_potato"), from: .allFoods) }

    private func numbers(_ state: MealState) -> [[Int]] { state.shown.map { $0.parts.map(\.number) } }

    @Test func rowsThatComeToHaveOneFoodShowAsOneWithTheirSumsAndTheOthersKeepTheirNumbers() throws {
        #expect(numbers(state()) == [[1], [2], [3]])
        #expect(state().shown.allSatisfy { !$0.isMerged && !$0.offersMerge })

        let state = state(.food(row: 3, to: .listed("white_rice"), from: .allFoods))
        #expect(numbers(state) == [[1, 3], [2]])
        let rice = state.shown[0]
        #expect(rice.number == 1 && rice.id == 1 && rice.name == "White rice" && rice.food == "white_rice" && rice.isMerged && !rice.offersMerge)
        #expect(near(state.amount(of: rice), 190 * 0.73))
        #expect(near(state.carbohydrate(of: rice), 190 * 0.73 * 0.311))
        #expect(rice.volume == 190)
        // The `Unknown food` part had no estimated grams.
        #expect(state.caption(of: rice) == MealState.Caption(estimatedGrams: 73, added: false, tag: nil, merged: 2))
        #expect(state.shown[1].number == 2)
    }

    @Test func rowsMergeHoweverTheyComeToHaveTheSameFood() {
        #expect(numbers(state(.add(row: 4, food: "chicken", grams: 30))) == [[1], [2, 4], [3]])
        #expect(numbers(state(.remove(row: 1), potato(3), potato(2), potato(1), .restore(row: 1))) == [[1, 2, 3]])
        let answer = [1, 3].map { RemoteFood(number: $0, name: "New potatoes", closest: "boiled_potato", grams: 40, carbohydrate: 7) }
        #expect(numbers(state(remote(.named, answer))) == [[1, 3], [2]])
        let whole = state(remote(.whole, answer))
        #expect(numbers(whole) == [[1, 3], [2]])
        #expect(whole.caption(of: whole.shown[0]) == MealState.Caption(estimatedGrams: 73, added: false, tag: "sonnet5.5", merged: 2))
        // One typed name is one food, whatever its rows were before.
        let typed = state(.food(row: 1, to: .named("Stew"), from: .allFoods), .food(row: 3, to: .named("Stew"), from: .allFoods))
        #expect(numbers(typed) == [[1, 3], [2]])
        // The part with no amount is left out of the sum.
        #expect(near(typed.amount(of: typed.shown[0]), 73))
    }

    @Test func rowsOfDifferentFoodsStayApart() {
        // Two names with one closest food.
        let breads = [(1, "Sourdough"), (3, "Garlic bread")].map { RemoteFood(number: $0.0, name: $0.1, closest: "white_bread", grams: 40, carbohydrate: 20) }
        #expect(numbers(state(remote(.whole, breads))) == [[1], [2], [3]])
        // A typed name and the database's food of that name.
        #expect(numbers(state(.food(row: 1, to: .named("Chicken"), from: .allFoods))) == [[1], [2], [3]])
        let unknown = TestMeal.estimate([TestMeal.food(1, nil, volume: 10, in: database), TestMeal.food(2, nil, volume: 20, in: database)], in: database)
        #expect(numbers(state(of: unknown)) == [[1], [2]])
        #expect(state(of: unknown).foods.count == 2)
    }

    @Test func aRemovedRowMergesOnlyWithOtherRemovedRows() {
        let one = state(potato(1), .remove(row: 1), potato(2), potato(3))
        #expect(numbers(one) == [[1], [2, 3]])
        #expect(one.shown.map(\.removed) == [true, false])
        let all = state(potato(2), potato(3), .remove(row: 2), .remove(row: 3))
        #expect(numbers(all) == [[1], [2, 3]])
        #expect(all.shown[1].removed)
    }

    @Test func splitShowsThePartsAndMergeJoinsThemAndNeitherIsACorrectionInEffect() {
        let rice = [TestMeal.food(1, "white_rice", volume: 100, in: database), TestMeal.food(2, "white_rice", volume: 50, in: database)]
        let estimate = TestMeal.estimate(rice, in: database)
        let split = state(.split(rows: [1, 2]), of: estimate)
        #expect(numbers(split) == [[1], [2]])
        #expect(split.shown.allSatisfy { $0.offersMerge })
        #expect(near(split.amount(of: split.shown[1]), 36.5))
        #expect(!split.corrected)
        #expect(split.totals == state(of: estimate).totals)
        // Lists of foods name it once all the same.
        #expect(split.foodNames == ["White rice"])

        let joined = state(.split(rows: [1, 2]), .merge(rows: [1, 2]), of: estimate)
        #expect(joined == state(of: estimate))
        #expect(numbers(joined) == [[1, 2]])
    }

    @Test func aSplitRowChangedToAnotherFoodMergesAgainLikeAnyOther() {
        let split: [Change] = [potato(1), potato(2), .split(rows: [1, 2])]
        #expect(numbers(state(split[0], split[1], split[2], potato(2))) == [[1], [2], [3]])
        let pasta = Change.food(row: 2, to: .listed("pasta"), from: .allFoods)
        #expect(numbers(state(split[0], split[1], split[2], pasta, potato(2))) == [[1, 2], [3]])
        #expect(numbers(state(split[0], split[1], split[2], .keepEstimate(row: 2), .add(row: 4, food: "chicken", grams: 5))) == [[1], [2, 4], [3]])
        // Removed and restored, it is still split.
        #expect(numbers(state(split[0], split[1], split[2], .remove(row: 2), .restore(row: 2))) == [[1], [2], [3]])
    }

    @Test func aFurtherRowOfASplitFoodStaysApartUntilMerge() {
        let split = state(potato(1), potato(2), .split(rows: [1, 2]), potato(3))
        #expect(numbers(split) == [[1], [2], [3]])
        #expect(split.shown.allSatisfy { $0.offersMerge })
        #expect(split.foods.map { $0.parts.map(\.number) } == [[1, 2, 3]])
        #expect(numbers(state(potato(1), potato(2), .split(rows: [1, 2]), potato(3), .merge(rows: [1, 2, 3]))) == [[1, 2, 3]])
    }

    @Test func aChangeOfFoodWorksOutEachPartFromItsOwnVolume() {
        let state = state(potato(1), potato(3))
        #expect(near(state.amount(of: state.rows[0]), 100 * 0.59))
        #expect(near(state.amount(of: state.rows[2]), 90 * 0.59))
        #expect(near(state.amount(of: state.shown[0]), 190 * 0.59))
    }

    /// The state after an amount is entered on the first row shown.
    private func entering(_ grams: Double, after changes: [Change]) -> MealState {
        let before = MealState(estimate: estimate, corrections: changes.map { Correction(change: $0) }, database: database)
        let all = changes + before.amounts(grams, of: before.shown[0])
        return MealState(estimate: estimate, corrections: all.map { Correction(change: $0) }, database: database)
    }

    @Test func anAmountIsSharedInProportionAndThePartsAddUpToIt() {
        let state = entering(100, after: [potato(1), potato(3)])
        #expect(near(state.amount(of: state.rows[0]), 100 * 100 / 190))
        #expect(near(state.amount(of: state.rows[2]), 100 * 90 / 190))
        #expect(near(state.amount(of: state.shown[0]), 100))
        #expect(state.rows[0].amountIsUsers && state.rows[2].amountIsUsers)

        // Equally from 0 g, and to the grams entered under a fraction.
        let equal = entering(50, after: [potato(1), potato(3), .amount(row: 1, grams: 0), .amount(row: 3, grams: 0)])
        #expect(near(equal.amount(of: equal.rows[0]), 25) && near(equal.amount(of: equal.rows[2]), 25))
        let half = entering(100, after: [potato(1), potato(3), .portion(.half)])
        #expect(near(half.amount(of: half.rows[0]), 100 * 100 / 190) && near(half.amount(of: half.shown[0]), 100))
        // Within the editor's range, as one row's is.
        let high = entering(12_000, after: [potato(1), potato(3)])
        #expect(near(high.amount(of: high.shown[0]), 9999))
    }

    /// 11.5: rows of rice, each of so many grams, after amounts entered on the merged row.
    private func rice(_ grams: [Double], entering amounts: [Double], then last: [Change] = []) -> MealState {
        let estimate = TestMeal.estimate(grams.enumerated().map { TestMeal.food($0 + 1, "white_rice", volume: $1 / 0.73, in: database) }, in: database)
        var state = MealState(estimate: estimate, database: database)
        var changes: [Change] = []
        for amount in amounts {
            changes += state.amounts(amount, of: state.shown[0])
            state = self.state(changes, of: estimate)
        }
        return self.state(changes + last, of: estimate)
    }

    private func state(_ changes: [Change], of estimate: Estimate) -> MealState {
        MealState(estimate: estimate, corrections: changes.map { Correction(change: $0) }, database: database)
    }

    @Test func anAmountIsJudgedByTheSumOfTheRowsOfOneFood() {
        // 20.33 g each rounds to each part's own estimate, and the sum does not.
        let more = rice([20, 20, 20], entering: [61])
        #expect(more.caption(of: more.shown[0]).estimatedGrams == 60)
        #expect(more.corrected)
        // Back at the sum that was estimated, with parts of 50.5 g for 50.4.
        let back = rice([50.4, 50.4], entering: [120, 101])
        #expect(back.caption(of: back.shown[0]).estimatedGrams == nil)
        #expect(!back.corrected)
        // Neither answer changes with a split.
        #expect(rice([20, 20, 20], entering: [61], then: [.split(rows: [1, 2, 3])]).corrected)
        #expect(!rice([50.4, 50.4], entering: [120, 101], then: [.split(rows: [1, 2])]).corrected)
        // A part a model set is not the user's: the amount set beside it equals its estimate.
        let named = state(.amount(row: 1, grams: 73), remote(.named, [1, 2].map { RemoteFood(number: $0, name: "Penne", closest: "pasta", grams: 5, carbohydrate: 4) }))
        #expect(numbers(named) == [[1, 2], [3]])
        #expect(!named.corrected)
    }

    @Test func keepingTheEstimateMergesWithTheRowGivenForItsFood() throws {
        let changes = [potato(1), Change.food(row: 2, to: .listed("white_rice"), from: .allFoods)]
        let state = state(changes, of: estimate)
        let kept = try #require(state.shown[0].parts[0].estimated?.sameFood)
        #expect(state.merges(changing: state.shown[0])[kept] == 2)
        #expect(numbers(self.state(changes + [.keepEstimate(row: 1)], of: estimate)) == [[1, 2], [3]])
    }

    @Test func anAmountGoesOnlyToThePartsThatHaveOne() {
        let state = state(.food(row: 1, to: .named("Stew"), from: .allFoods), .food(row: 3, to: .named("Stew"), from: .allFoods))
        #expect(state.amounts(120, of: state.shown[0]) == [.amount(row: 1, grams: 120)])
        #expect(self.state().amounts(120, of: self.state().shown[2]).isEmpty)
    }

    @Test func theRowAChoiceWouldMergeWithIsTheOneItThenMergesWith() throws {
        let rows = state(.food(row: 3, to: .named("Stew"), from: .allFoods))
        let merges = rows.merges(changing: rows.shown[1])
        let rice = try #require(database.food("white_rice"))
        #expect(merges == [MealState.SameFood(rice): 1, MealState.SameFood(typed: "Stew"): 3])
        #expect(rows.merges(changing: nil).count == 3)
        // Not with a removed row, nor with rows that are split; and a merged row's own food is not offered.
        #expect(state(.remove(row: 1)).merges(changing: nil).values.sorted() == [2])
        let split = state(potato(1), potato(2), .split(rows: [1, 2]))
        #expect(split.merges(changing: split.shown[2]).isEmpty)
        #expect(split.merges(changing: split.shown[0]).isEmpty)
        let merged = state(potato(1), potato(2))
        #expect(merged.merges(changing: merged.shown[0]).isEmpty)
        #expect(merged.merges(changing: merged.shown[1]).values.sorted() == [1])
    }

    @Test func theRowShownIsFoundByAnyOfItsPartsAndATypedNameIsWeighedAsItself() {
        let state = state(potato(1), potato(3), .food(row: 2, to: .named("Tofu"), from: .allFoods))
        #expect(state.shown(holding: 3)?.number == 1)
        #expect(state.shown(holding: 9) == nil)
        #expect(state.rows.map(\.weighedAs) == ["boiled_potato", "Tofu", "boiled_potato"])
        #expect(self.state().rows[2].weighedAs == "Unknown food")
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
                let change: Change = switch Int.random(in: 0...10, using: &random) {
                case 0: .food(row: row, to: .listed(keys.randomElement(using: &random) ?? "pasta"), from: .allFoods)
                case 1: .food(row: row, to: .named("Something"), from: .allFoods)
                case 2: .amount(row: row, grams: Double.random(in: -500...12_000, using: &random))
                case 3: .remove(row: row)
                case 4: .restore(row: row)
                case 5: .keepEstimate(row: row)
                case 6: .add(row: row, food: keys.randomElement(using: &random) ?? "pasta", grams: Double.random(in: -50...400, using: &random))
                case 7: .split(rows: [row, row + 1])
                case 8: .merge(rows: [row, row + 1])
                case 9: .portion(Fraction.allCases.randomElement(using: &random) ?? .all)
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
                #expect(state.shown.flatMap { $0.parts.map(\.number) }.sorted() == state.rows.map(\.number).sorted())
                let (shown, single) = (state.shown.compactMap(state.amount), state.rows.compactMap(state.amount))
                #expect(abs(shown.reduce(0, +) - single.reduce(0, +)) < 1e-6)
                let never = corrections.filter { if case .split = $0.change { false } else if case .merge = $0.change { false } else { true } }
                let whole = MealState(estimate: estimate, corrections: never, database: database)
                #expect(whole.totals == state.totals)
                #expect(whole.corrected == state.corrected)
            }
        }
    }

    @Test func correctionsRoundTripThroughCodable() throws {
        let changes: [Change] = [
            .food(row: 1, to: .listed("pasta"), from: .shortlist(position: 2, heading: .recent)), .food(row: 1, to: .named("Dal"), from: .allFoods),
            .amount(row: 1, grams: 12), .remove(row: 1), .restore(row: 1), .keepEstimate(row: 1), .add(row: 4, food: "apple", grams: 80),
            .split(rows: [1, 2]), .merge(rows: [1, 2]),
            .portion(.half), remote(.whole, [RemoteFood(number: 1, name: "Rice", closest: nil, grams: 1, carbohydrate: 1)]),
        ]
        let corrections = changes.map { Correction(author: .model(identifier: "claude-sonnet-5-5"), change: $0) }
        #expect(try JSONDecoder().decode([Correction].self, from: JSONEncoder().encode(corrections)) == corrections)
    }
}

extension SeededRandom: RandomNumberGenerator {}
