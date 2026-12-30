@testable import Estimation
import FoodLookup
import Foundation
@testable import Medata
import Records
import Testing

/// What the review and meal detail read of a meal (estimation 5.2, 9.1, 9.4, 9.5, 10.14, 11.1).
@MainActor
struct MealTextTests {
    private let potato = Serving(unit: "potato", plural: "potatoes", gramsPerUnit: 90, step: 0.5)

    @Test func gramsAndVolumeAreRoundedToTheNearestWholeNumber() {
        #expect(MealText.grams(179.5) == "180 g")
        #expect(MealText.grams(179.49) == "179 g")
        #expect(MealText.volume(89.6) == "90 cm³")
        #expect(MealText.total(46.7) == "47 g carbs")
    }

    @Test func servingsAreRoundedToTheNearestHalfUnit() {
        #expect(MealText.amount(180, serving: potato) == "≈ 2 potatoes · 180 g")
        #expect(MealText.amount(90, serving: potato) == "≈ 1 potato · 90 g")
        #expect(MealText.amount(140, serving: potato) == "≈ 1½ potatoes · 140 g")
        #expect(MealText.amount(40, serving: potato) == "≈ ½ potato · 40 g")
        #expect(MealText.amount(200, serving: potato) == "≈ 2 potatoes · 200 g")
        #expect(MealText.amount(10, serving: potato) == "≈ 0 potatoes · 10 g")
    }

    @Test func aFoodWithNoServingShowsGramsAlone() {
        #expect(MealText.amount(180.4, serving: nil) == "180 g")
    }

    @Test func aMergedRowSaysHowManyPartsItHasAndAFoodWhichRowItMergesWith() {
        #expect(MealText.merged(2) == "2 merged")
        #expect(MealText.merges(with: 1) == "Merges with row 1")
    }

    @Test func aRowsCaptionsAreALineEach() {
        #expect(MealText.captions(.init(estimatedGrams: nil, added: false, tag: nil, merged: nil)).isEmpty)
        #expect(MealText.captions(.init(estimatedGrams: 160, added: true, tag: nil, merged: nil)) == ["added", "estimated 160 g"])
        #expect(MealText.captions(.init(estimatedGrams: 160, added: false, tag: nil, merged: 2)) == ["2 merged", "estimated 160 g"])
    }

    @Test func theRecordLabelFollowsTheTotalAndIsRecordAloneWithNone() {
        #expect(MealText.record(46.6) == "Record 47 g")
        #expect(MealText.record(nil) == "Record")
    }

    @Test func theMassLineAddsFatOnlyWithAFatTotal() {
        #expect(MealText.massLine(plate: 214.2, fat: nil) == "≈ 214 g on plate")
        #expect(MealText.massLine(plate: 214.2, fat: 11.8) == "≈ 214 g on plate · 12 g fat")
    }

    /// voice 2.1, 2.2
    @Test func aRecordedFoodsLineNamesItsAmountFigureAndSource() {
        let table = FoodSource(kind: .table, name: "CoFID 2021")
        func muffin(_ amount: MatchedAmount?) -> FoodMatch { FoodMatch(food: "Muffin", figure: .per100Grams(47.8), source: table, amount: amount) }
        let stated = muffin(MatchedAmount(grams: 160, isStated: true, source: nil))
        #expect(MealText.spoken(stated, carbohydrate: 76) == "Muffin, 160 g: 76 g carbohydrate, CoFID 2021")
        let usual = muffin(MatchedAmount(grams: 100, isStated: false, source: table))
        #expect(MealText.spoken(usual, carbohydrate: 48) == "Muffin, 100 g (usual serving): 48 g carbohydrate, CoFID 2021")
    }

    @Test func aFoodWhoseSourceGivesNoWeightHasItsServings() {
        func latte(_ servings: Double) -> FoodMatch {
            let place = FoodSource(kind: .publisher, name: "Insomnia")
            return FoodMatch(food: "Latte", figure: .perServing(19), source: place, amount: MatchedAmount(servings: servings, grams: nil, isStated: servings != 1, source: place))
        }
        #expect(MealText.spoken(latte(1), carbohydrate: 19) == "Latte, 1 serving: 19 g carbohydrate, Insomnia")
        #expect(MealText.spoken(latte(2), carbohydrate: 38) == "Latte, 2 servings: 38 g carbohydrate, Insomnia")
    }

    @Test func aFoodToChooseNamesItsAmountAndFigure() {
        let source = FoodSource(kind: .table, name: "CoFID 2021")
        func milk(_ amount: MatchedAmount?) -> FoodMatch { FoodMatch(food: "Milk", figure: .per100Grams(4.7), source: source, amount: amount) }
        #expect(MealText.option(milk(MatchedAmount(grams: 200, isStated: false, source: source))) == "Milk, 200 g: 9 g")
        #expect(MealText.option(milk(nil)) == "Milk")
        #expect(MealText.figure(.per100Grams(4.7)) == "4.7 g per 100 g")
        #expect(MealText.figure(.perServing(38)) == "38 g per serving")
    }

    @Test func theCaptureLineNamesThePathTheMethodAndTheTime() throws {
        let zone = try #require(TimeZone(identifier: "Europe/Dublin"))
        let time = try #require(ISO8601DateFormatter().date(from: "2026-08-25T13:32:00Z"))
        #expect(MealText.captureLine(path: .oneView, method: .depth, time: time, zone: zone) == "1-VIEW · depth · 25 Aug 2026, 14:32")
        #expect(MealText.captureLine(path: .twoView, method: nil, time: time, zone: zone) == "2-VIEW · 25 Aug 2026, 14:32")
    }

    @Test func theQuickAddNameJoinsTheFirstTwoNamesAndCountsTheRest() {
        #expect(QuickAddName.make(["White rice"]) == "White rice")
        #expect(QuickAddName.make(["White rice", "Chicken"]) == "White rice + Chicken")
        #expect(QuickAddName.make(["White rice", "Chicken", "Peas", "Milk"]) == "White rice + Chicken +2")
        #expect(QuickAddName.make([]).isEmpty)
    }

    @Test func aFoodOnTwoRowsIsOnceInTheQuickAddNameMergedAndSplit() throws {
        let database = try #require(AppModels.foodDatabase)
        for further in [[], [Change.split(rows: [1, 2])]] {
            let changes = [Change.food(row: 2, to: .listed("white_rice"), from: .allFoods)] + further
            let state = MealState(
                estimate: .fixture(["white_rice", "chicken", "pasta"], database: database), corrections: changes.map { Correction(change: $0) },
                database: database
            )
            #expect(QuickAddName.make(state.foodNames) == "White rice + Pasta")
        }
    }

    @Test func eachNameIsCutAtItsFirstComma() {
        #expect(QuickAddName.make(["Potato, boiled, in skin", "Beans, baked"]) == "Potato + Beans")
    }

    @Test func aLongNameIsCutToWhatAPresetMayHave() throws {
        let name = QuickAddName.make([String(repeating: "a", count: 30), String(repeating: "b", count: 30)])
        #expect(name == String(repeating: "a", count: 30) + " + " + String(repeating: "b", count: 7))
        #expect(name.count == 40)
        #expect(try Presets.validated(Preset(name: name, carbs: 47)).name == name)
    }

    @Test func aQuickAddNeedsATotalFrom1To999Grams() {
        #expect(!QuickAddName.allows(nil))
        #expect(!QuickAddName.allows(0.4))
        #expect(QuickAddName.allows(0.6))
        #expect(QuickAddName.allows(999.4))
        #expect(!QuickAddName.allows(999.6))
    }
}
