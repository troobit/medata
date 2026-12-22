import Foundation
import Testing
@testable import Estimation

/// The meal state and its corrections (5.7, 5.8, 10.1 to 10.12, 11.3 to 11.5, 12.4, 12.5, 12.11, 12.12).
struct MealStateTests {
    /// White rice 200 cm³ (146 g, 46.72 g carbohydrate), chicken 100 cm³ (90 g, none) and an
    /// `Unknown food` of 50 cm³.
    static let estimate = Estimates.make([(Scores.rice, 200), (Scores.chicken, 100), (Scores.unknown, 50)])
    static let tag = "sonnet5.5"

    static func state(_ changes: Change..., estimate: Estimate = estimate, database: FoodDatabase = Estimates.database) -> MealState {
        MealState(estimate: estimate, corrections: changes.map(Estimates.user), database: database)
    }

    static func row(_ state: MealState, _ number: Int) -> MealRow {
        state.rows.first { $0.number == number }!
    }

    static func whole(_ foods: [RemoteFood], added: [RemoteFood] = []) -> Correction {
        Estimates.model(RemoteApplication(way: .whole, tag: tag, answer: RemoteAnswer(foods: foods, added: added)))
    }

    static func named(_ foods: [RemoteFood], added: [RemoteFood] = []) -> Correction {
        Estimates.model(RemoteApplication(way: .named, tag: tag, answer: RemoteAnswer(foods: foods, added: added)))
    }

    // MARK: The estimate

    @Test func theEstimatesRowsAndTotals() {
        let rice = Self.estimate.foods[0]
        #expect(rice.name == "White rice" && rice.food == "white_rice" && rice.kind == .solid)
        #expect(Estimates.close(rice.mass, 146) && Estimates.close(rice.carbohydrate, 46.72) && Estimates.close(rice.fat, 0.438))
        let unknown = Self.estimate.foods[2]
        #expect(unknown.name == "Unknown food" && unknown.food == nil && unknown.kind == .unknown)
        #expect(unknown.volume == 50 && unknown.mass == nil && unknown.carbohydrate == nil && unknown.composition == nil)

        let state = Self.state()
        #expect(state.rows.map(\.number) == [1, 2, 3])
        #expect(state.rows.map(\.current.name) == ["White rice", "Chicken", "Unknown food"])
        #expect(Self.row(state, 3).amount(.all) == nil)
        #expect(Estimates.close(state.totals.carbohydrate, 46.72) && Estimates.close(state.totals.mass, 236) && Estimates.close(state.totals.fat, 3.678))
        #expect(state.totals == Self.estimate.totals)
        #expect(state.estimatedTotal == Self.estimate.totals.carbohydrate)
        #expect(!state.corrected && state.modelTag == nil)
        // The row's carbohydrate is the estimate's to the bit.
        #expect(Self.row(state, 1).carbohydrate(.all) == rice.carbohydrate)
    }

    // MARK: Each change

    @Test func aListedFoodTakesItsMassFromTheMeasuredVolumeWithItsFactorAndDensity() {
        let database = Estimates.calibrating("brown_rice", ["depth": CalibrationFactor(factor: 1.2, status: .calibrated, deviceVerified: true)])
        let state = Self.state(.food(row: 1, to: .listed("brown_rice"), from: .shortlist(position: 1, heading: .suggested)), database: database)
        let row = Self.row(state, 1)
        #expect(row.current.name == "Brown rice" && row.current.food == "brown_rice" && row.setBy == .user)
        #expect(Estimates.close(row.amount(.all), 200 * 1.2 * 0.76))
        #expect(Estimates.close(row.carbohydrate(.all), 200 * 1.2 * 0.76 * 0.32))
        #expect(Estimates.close(row.fat(.all), 200 * 1.2 * 0.76 * 0.009))
        #expect(!row.amountIsUsers)
    }

    @Test func choosingTheEstimatedFoodAgainGivesTheEstimatedAmountToTheBit() {
        let state = Self.state(.food(row: 1, to: .listed("white_rice"), from: .allFoods))
        #expect(Self.row(state, 1).current == Self.row(state, 1).estimated)
    }

    @Test func anAmountTheUserSetIsKeptWhenTheFoodChanges() {
        let state = Self.state(.amount(row: 1, grams: 100), .food(row: 1, to: .listed("pasta"), from: .allFoods))
        let row = Self.row(state, 1)
        #expect(row.amount(.all) == 100 && row.amountIsUsers)
        #expect(Estimates.close(row.carbohydrate(.all), 26))
    }

    @Test func notInTheDatabaseRenamesAndLeavesTheFigures() {
        let before = Self.row(Self.state(), 1)
        let row = Self.row(Self.state(.food(row: 1, to: .named("Risotto"), from: .allFoods)), 1)
        #expect(row.current.name == "Risotto" && row.setBy == .user)
        #expect(row.current.food == before.current.food && row.amount(.all) == before.amount(.all))
        #expect(row.carbohydrate(.all) == before.carbohydrate(.all))
        let unknown = Self.row(Self.state(.food(row: 3, to: .named("Gravy"), from: .allFoods)), 3)
        #expect(unknown.current.name == "Gravy" && unknown.amount(.all) == nil && unknown.carbohydrate(.all) == nil)
    }

    @Test func anAmountIsClampedToZeroTo9999Grams() {
        #expect(Self.row(Self.state(.amount(row: 1, grams: 12_000)), 1).amount(.all) == 9999)
        #expect(Self.row(Self.state(.amount(row: 1, grams: -5)), 1).amount(.all) == 0)
        let row = Self.row(Self.state(.amount(row: 1, grams: 180)), 1)
        #expect(row.amount(.all) == 180 && row.amountIsUsers && row.setBy == .user)
        #expect(Estimates.close(row.carbohydrate(.all), 57.6))
    }

    @Test func removeTakesARowOutOfTheTotalsAndRestorePutsItBack() {
        let removed = Self.state(.remove(row: 1))
        #expect(Self.row(removed, 1).removed && removed.rows.count == 3)
        #expect(removed.totals.carbohydrate == 0 && removed.totals.mass == 90)
        #expect(Self.state(.remove(row: 1), .restore(row: 1)).totals == Self.estimate.totals)
    }

    @MainActor @Test func keepTheEstimateReturnsTheRowAndTheCorrectionStaysInTheList() {
        let editor = MealEditor(estimate: Self.estimate, database: Estimates.database)
        editor.apply(Estimates.user(.food(row: 1, to: .listed("pasta"), from: .allFoods)))
        editor.apply(Estimates.user(.amount(row: 1, grams: 30)))
        editor.apply(Estimates.user(.keepEstimate(row: 1)))
        let state = editor.state
        #expect(editor.corrections.map(\.change) == [
            .food(row: 1, to: .listed("pasta"), from: .allFoods), .amount(row: 1, grams: 30), .keepEstimate(row: 1),
        ])
        let row = Self.row(state, 1)
        #expect(row.current == row.estimated && row.setBy == .estimate && !row.amountIsUsers)
        #expect(state.totals == Self.estimate.totals)
    }

    @Test func aFoodIsAddedAtOneServingOrAHundredGrams() throws {
        let state = Self.state()
        let rice = try #require(Estimates.database.food("white_rice"))
        #expect(state.addition(of: rice) == .add(row: 4, food: "white_rice", grams: 50))
        let water = try #require(Estimates.database.food("water"))
        #expect(state.addition(of: water) == .add(row: 4, food: "water", grams: 100))

        let added = Self.state(state.addition(of: rice))
        let row = Self.row(added, 4)
        #expect(row.added && row.estimated == nil && row.setBy == .user && row.current.name == "White rice")
        #expect(row.amount(.all) == 50 && Estimates.close(row.carbohydrate(.all), 16))
        #expect(added.rows.map(\.number) == [1, 2, 3, 4])
        #expect(Estimates.close(added.totals.carbohydrate, 46.72 + 16))
    }

    @Test func aFractionReplacesTheOneInEffectAndNeverCompounds() {
        let amount = { (state: MealState) in Self.row(state, 1).amount(state.fraction) }
        #expect(Estimates.close(amount(Self.state(.portion(.half))), 73))
        #expect(Estimates.close(amount(Self.state(.portion(.half), .portion(.quarter))), 36.5))
        #expect(Estimates.close(amount(Self.state(.portion(.half), .portion(.threeQuarters))), 109.5))
        #expect(Self.state(.portion(.half), .portion(.all)).totals == Self.estimate.totals)
        #expect(Estimates.close(Self.state(.portion(.half)).totals.carbohydrate, 23.36))
    }

    @Test func anAmountSetUnderAHalfShowsAsSet() {
        let state = Self.state(.portion(.half), .amount(row: 1, grams: 100))
        #expect(Self.row(state, 1).amount(state.fraction) == 100)
        let all = Self.state(.portion(.half), .amount(row: 1, grams: 100), .portion(.all))
        #expect(Self.row(all, 1).amount(all.fraction) == 200)
    }

    @Test func choosingAFoodForUnknownFoodGivesItAnAmountAndNutrients() {
        let state = Self.state(.food(row: 3, to: .listed("white_rice"), from: .allFoods))
        let row = Self.row(state, 3)
        #expect(row.current.name == "White rice")
        #expect(Estimates.close(row.amount(.all), 36.5) && Estimates.close(row.carbohydrate(.all), 11.68))
        #expect(Estimates.close(state.totals.carbohydrate, 46.72 + 11.68))
    }

    @Test(arguments: [
        [Change.food(row: 1, to: .listed("pasta"), from: .allFoods), .keepEstimate(row: 1)],
        [.amount(row: 2, grams: 400), .keepEstimate(row: 2)],
        [.remove(row: 1), .restore(row: 1)],
        [.portion(.quarter), .portion(.all)],
        [.add(row: 4, food: "white_bread", grams: 36), .remove(row: 4)],
    ])
    func aChangeThenItsOppositeRestoresTheTotals(changes: [Change]) {
        let state = MealState(estimate: Self.estimate, corrections: changes.map(Estimates.user), database: Estimates.database)
        #expect(state.totals == Self.estimate.totals)
        let changed = MealState(estimate: Self.estimate, corrections: [Estimates.user(changes[0])], database: Estimates.database)
        #expect(changed.totals != Self.estimate.totals)
    }

    @Test func totalsArePresentOnlyWhereARowHasTheValueAndARemovedRowIsOutside() {
        let unknown = Estimates.make([(Scores.unknown, 80)])
        let state = Self.state(estimate: unknown)
        #expect(state.totals == Totals(carbohydrate: nil, mass: nil, fat: nil))
        #expect(state.estimatedTotal == nil)
        #expect(Self.state(.remove(row: 1), .remove(row: 2), .remove(row: 3)).totals == Totals(carbohydrate: nil, mass: nil, fat: nil))

        // A model's food with no closest food has carbohydrate and no fat.
        let gravy = RemoteFood(number: 1, name: "Gravy", closest: nil, grams: 100, carbohydrate: 20, outline: nil)
        let named = MealState(estimate: unknown, corrections: [Self.whole([gravy])], database: Estimates.database)
        #expect(named.totals == Totals(carbohydrate: 20, mass: 100, fat: nil))
    }

    // MARK: Remote answers

    static let jasmine = RemoteFood(number: 1, name: "Jasmine rice", closest: "white_rice", grams: 180, carbohydrate: 50, outline: nil)
    static let sameChicken = RemoteFood(number: 2, name: "Chicken", closest: "chicken", grams: 90.4, carbohydrate: 0, outline: nil)
    static let gravy = RemoteFood(number: 3, name: "Gravy", closest: nil, grams: 40, carbohydrate: 4, outline: nil)
    static let roll = RemoteFood(
        number: nil, name: "Bread roll", closest: "white_bread", grams: 60, carbohydrate: 30,
        outline: [OutlinePoint(x: 0.1, y: 0.1), OutlinePoint(x: 0.2, y: 0.1), OutlinePoint(x: 0.15, y: 0.2)]
    )

    @Test func aWholeAnswerSetsEachRowAndAddsItsFurtherFoods() {
        let state = MealState(
            estimate: Self.estimate, corrections: [Self.whole([Self.jasmine, Self.sameChicken, Self.gravy], added: [Self.roll])],
            database: Estimates.database
        )
        let rice = Self.row(state, 1)
        #expect(rice.current.name == "Jasmine rice" && rice.current.food == "white_rice" && rice.amount(.all) == 180)
        #expect(Estimates.close(rice.carbohydrate(.all), 50) && Estimates.close(rice.fat(.all), 180 * 0.003))
        #expect(rice.setBy == .model(tag: Self.tag) && !rice.amountIsUsers)
        let gravy = Self.row(state, 3)
        #expect(gravy.current.food == nil && gravy.fat(.all) == nil && Estimates.close(gravy.carbohydrate(.all), 4))
        let roll = Self.row(state, 4)
        #expect(roll.added && roll.estimated == nil && roll.outline == Self.roll.outline && roll.setBy == .model(tag: Self.tag))
        #expect(state.rows.map(\.number) == [1, 2, 3, 4])
        #expect(Estimates.close(state.totals.carbohydrate, 50 + 0 + 4 + 30))
        #expect(Estimates.close(state.totals.mass, 180 + 90.4 + 40 + 60))
        // The estimate is untouched.
        #expect(state.estimate == Self.estimate && state.estimatedTotal == Self.estimate.totals.carbohydrate)
    }

    @Test func aNamedAnswerChangesOnlyTheFoodsItGivesAClosestFoodForAndAddsNothing() {
        let brown = RemoteFood(number: 1, name: "Brown basmati", closest: "brown_rice", grams: 300, carbohydrate: 90, outline: nil)
        let state = MealState(estimate: Self.estimate, corrections: [Self.named([brown, Self.gravy], added: [Self.roll])], database: Estimates.database)
        let rice = Self.row(state, 1)
        #expect(rice.current.name == "Brown rice" && rice.current.food == "brown_rice" && rice.setBy == .model(tag: Self.tag))
        #expect(Estimates.close(rice.amount(.all), 200 * 0.76) && Estimates.close(rice.carbohydrate(.all), 200 * 0.76 * 0.32))
        #expect(Self.row(state, 3) == Self.row(Self.state(), 3))
        #expect(state.rows.count == 3)
    }

    @Test func aModelsRowStepsByItsClosestFoodsServingAndTakesItsFat() {
        let state = MealState(
            estimate: Self.estimate, corrections: [Self.whole([Self.jasmine, Self.gravy], added: [Self.roll])], database: Estimates.database
        )
        #expect(state.stepGrams(of: Self.row(state, 1)) == 50)
        #expect(state.stepGrams(of: Self.row(state, 3)) == 10)
        #expect(state.stepGrams(of: Self.row(state, 4)) == 18)
        #expect(Estimates.close(Self.row(state, 4).fat(.all), 60 * 0.019))
    }

    // MARK: Markers and captions

    @Test func correctedFollowsTheUsersCorrectionsInEffect() throws {
        let rice = try #require(Estimates.database.food("white_rice"))
        let estimatedGrams = try #require(Self.estimate.foods[0].mass).rounded()
        let cases: [(changes: [Change], corrected: Bool)] = [
            ([], false),
            ([.portion(.half)], true),
            ([.portion(.half), .portion(.all)], false),
            ([.food(row: 1, to: .listed("pasta"), from: .allFoods)], true),
            ([.food(row: 1, to: .listed("pasta"), from: .allFoods), .keepEstimate(row: 1)], false),
            ([.food(row: 1, to: .named("White rice"), from: .allFoods)], false),
            ([.amount(row: 1, grams: 200)], true),
            ([.amount(row: 1, grams: estimatedGrams)], false),
            ([.remove(row: 2)], true),
            ([.remove(row: 2), .restore(row: 2)], false),
            ([Self.state().addition(of: rice)], true),
            ([Self.state().addition(of: rice), .remove(row: 4)], false),
        ]
        for (changes, corrected) in cases {
            #expect(MealState(estimate: Self.estimate, corrections: changes.map(Estimates.user), database: Estimates.database).corrected == corrected)
        }
    }

    @Test func theModelTagFollowsTheRowsAsAModelSetThem() {
        let state = { (corrections: [Correction]) in MealState(estimate: Self.estimate, corrections: corrections, database: Estimates.database) }
        let answered = state([Self.whole([Self.jasmine, Self.sameChicken])])
        #expect(answered.modelTag == Self.tag && !answered.corrected)
        #expect(answered.tag(of: Self.row(answered, 1)) == Self.tag)
        // Equal name, whole grams and whole grams of carbohydrate to the on-device row: no tag.
        #expect(answered.tag(of: Self.row(answered, 2)) == nil)
        #expect(state([Self.whole([Self.sameChicken])]).modelTag == nil)

        // Changed or reverted by the user since: no tag.
        let changed = state([Self.whole([Self.jasmine]), Estimates.user(.amount(row: 1, grams: 150))])
        #expect(changed.modelTag == nil && changed.corrected)
        let reverted = state([Self.whole([Self.jasmine]), Estimates.user(.keepEstimate(row: 1))])
        #expect(reverted.modelTag == nil && !reverted.corrected)

        // A food a model added carries the tag.
        let added = state([Self.whole([], added: [Self.roll])])
        #expect(added.modelTag == Self.tag && added.tag(of: Self.row(added, 4)) == Self.tag)
        // A model's added food the user removed is a correction in effect.
        #expect(state([Self.whole([], added: [Self.roll]), Estimates.user(.remove(row: 4))]).corrected)
    }

    @Test func rowCaptionsNameTheEstimatedGramsAnAddedFoodAndTheTag() throws {
        let rice = try #require(Estimates.database.food("white_rice"))
        #expect(Self.state().caption(of: Self.row(Self.state(), 1)) == RowCaption(estimatedGrams: nil, added: false, tag: nil))

        let stepped = Self.state(.amount(row: 1, grams: 196))
        #expect(stepped.caption(of: Self.row(stepped, 1)) == RowCaption(estimatedGrams: 146, added: false, tag: nil))
        let same = Self.state(.amount(row: 1, grams: 146.3))
        #expect(same.caption(of: Self.row(same, 1)).estimatedGrams == nil)
        let half = Self.state(.portion(.half))
        #expect(half.caption(of: Self.row(half, 1)).estimatedGrams == 146)
        // A row with no amount as estimated has nothing to compare.
        let named = Self.state(.food(row: 3, to: .listed("white_rice"), from: .allFoods))
        #expect(named.caption(of: Self.row(named, 3)).estimatedGrams == nil)

        let added = Self.state(Self.state().addition(of: rice))
        #expect(added.caption(of: Self.row(added, 4)) == RowCaption(estimatedGrams: nil, added: true, tag: nil))

        let answered = MealState(estimate: Self.estimate, corrections: [Self.whole([Self.jasmine])], database: Estimates.database)
        #expect(answered.caption(of: Self.row(answered, 1)) == RowCaption(estimatedGrams: 146, added: false, tag: Self.tag))
    }

    // MARK: Property

    /// Seeded random corrections: the estimate's values never change and no amount is below zero.
    @Test(arguments: 1...20)
    func randomCorrectionsLeaveTheEstimateAsItWasAndNoAmountBelowZero(seed: UInt64) {
        var random = Seeded(seed)
        let original = Self.estimate
        var state = MealState(estimate: original, database: Estimates.database)
        var corrections: [Correction] = []
        for _ in 0..<40 {
            let correction = Self.randomCorrection(state, &random)
            corrections.append(correction)
            state.apply(correction)
            #expect(state.estimate == original)
            #expect(state.rows.allSatisfy { ($0.amount(state.fraction) ?? 0) >= 0 })
            #expect(state.rows.allSatisfy { ($0.carbohydrate(state.fraction) ?? 0) >= 0 })
        }
        #expect(state.estimatedTotal == original.totals.carbohydrate)
        // The fold of the whole list is the state reached one correction at a time.
        let folded = MealState(estimate: original, corrections: corrections, database: Estimates.database)
        #expect(folded.rows == state.rows && folded.fraction == state.fraction)
    }

    static func randomCorrection(_ state: MealState, _ random: inout Seeded) -> Correction {
        let row = state.rows.randomElement(using: &random)!.number
        let key = FoodList.keys.randomElement(using: &random)!
        let grams = Double(Int.random(in: -500...12_000, using: &random)) / 3
        switch Int.random(in: 0..<10, using: &random) {
        case 0: return Estimates.user(.food(row: row, to: .listed(key), from: .allFoods))
        case 1: return Estimates.user(.food(row: row, to: .named("Named \(row)"), from: .allFoods))
        case 2: return Estimates.user(.amount(row: row, grams: grams))
        case 3: return Estimates.user(.remove(row: row))
        case 4: return Estimates.user(.restore(row: row))
        case 5: return Estimates.user(.keepEstimate(row: row))
        case 6: return Estimates.user(state.addition(of: Estimates.database.food(key)!))
        case 7: return Estimates.user(.portion(Fraction.allCases.randomElement(using: &random)!))
        default:
            let food = RemoteFood(
                number: row, name: "Model \(row)", closest: Bool.random(using: &random) ? key : nil, grams: max(grams, 0),
                carbohydrate: max(grams, 0) / 2, outline: nil
            )
            let way: RemoteWay = Bool.random(using: &random) ? .whole : .named
            return Estimates.model(RemoteApplication(way: way, tag: tag, answer: RemoteAnswer(foods: [food], added: [])))
        }
    }
}
