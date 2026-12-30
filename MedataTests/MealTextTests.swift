@testable import Estimation
import FoodLookup
import Foundation
@testable import Medata
import Records
import Testing

/// What the review and meal detail read of a meal (estimation 5.2, 9.1, 9.4, 9.5, 10.14, 11.1).
@MainActor
struct MealTextTests {
    private let potato = Serving(unit: "potato", plural: "potatoes", gramsPerUnit: 90, step: 0.5, source: "a table")

    @Test func gramsAndVolumeAreRoundedToTheNearestWholeNumber() {
        #expect(MealText.grams(179.5) == "180 g")
        #expect(MealText.grams(179.49) == "179 g")
        #expect(MealText.volume(89.6) == "90 cm³")
        #expect(MealText.total(46.7) == "47 g carbs")
    }

    /// A meal on screen and a looked-up food round as the meal's record does (lookup 2.5).
    @Test(arguments: [-0.5, 0, 0.49, 0.5, 37.5, 38.24, 998.5])
    func wholeGramsAreTheMealsOwnRounding(value: Double) {
        #expect(MealText.whole(value) == MealState.whole(value))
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

    // MARK: a looked-up food's working (lookup 2.5)

    private static let table = FoodSource(kind: .table, name: "CoFID 2021, 11-862")
    private static let portion = FoodSource(kind: .table, name: "Irish Food Portion Sizes Database First edition, 2013, Muffins")
    private static let quickAdd = FoodSource(kind: .quickAdd, name: "Quick add")

    private func match(_ figure: NutrientFigure, _ amount: MatchedAmount?, source: FoodSource = table) -> FoodMatch {
        FoodMatch(food: "Muffin", figure: figure, source: source, amount: amount)
    }

    @Test func statedGramsAreTheFigureTimesTheGramsAndTheSource() {
        let stated = match(.per100Grams(47.8), MatchedAmount(grams: 80, isStated: true, source: nil))
        #expect(MealText.working(stated) == ["80 g × 47.8 g per 100 g = 38 g", "CoFID 2021, 11-862"])
    }

    @Test func statedGramsAreNotRounded() {
        let stated = match(.per100Grams(50), MatchedAmount(grams: 12.5, isStated: true, source: nil))
        #expect(MealText.working(stated).first == "12.5 g × 50 g per 100 g = 6 g")
    }

    @Test func gramsFromAServingShowTheServingAndItsSource() {
        let two = match(.per100Grams(47.8), MatchedAmount(servings: 2, grams: 200, isStated: true, source: Self.portion))
        #expect(MealText.working(two) == [
            "2 × 100 g = 200 g", Self.portion.name, "200 g × 47.8 g per 100 g = 96 g", "CoFID 2021, 11-862",
        ])
    }

    /// Rounding the grams first would give 86 g × 59 g per 100 g, which is 51 g.
    @Test func halfServingsKeepTheirGramsUnrounded() {
        let amount = MatchedAmount(servings: 1.5, grams: 85.5, isStated: true, source: Self.portion)
        let lines = MealText.working(match(.per100Grams(59), amount))
        #expect(lines[0] == "1.5 × 57 g = 85.5 g")
        #expect(lines[2] == "85.5 g × 59 g per 100 g = 50 g")
    }

    @Test func aDrinksVolumeShowsItsDensityAndItsSourceOnTheirOwnLines() {
        let density = FoodSource(kind: .table, name: "density of Beer")
        let amount = MatchedAmount(grams: 568 * 1.01, isStated: true, source: density, millilitres: 568)
        let stout = match(.per100Grams(3.2), amount, source: FoodSource(kind: .table, name: "CoFID 2021, 17-767"))
        #expect(MealText.working(stout) == [
            "568 ml × 1.01 g per ml = 574 g", "density of Beer", "574 g × 3.2 g per 100 g = 18 g", "CoFID 2021, 17-767",
        ])
    }

    @Test func aFigureForAServingIsTheServingsTimesIt() {
        let two = match(.perServing(31.5), MatchedAmount(servings: 2, grams: nil, isStated: true, source: Self.quickAdd), source: Self.quickAdd)
        #expect(MealText.working(two) == ["2 × 31.5 g per serving = 63 g", "Quick add"])
    }

    @Test func aMissingAmountShowsTheFigureAndNoResult() {
        #expect(MealText.working(match(.per100Grams(47.8), nil)) == ["47.8 g per 100 g · amount missing", "CoFID 2021, 11-862"])
        #expect(MealText.working(match(.perServing(31.5), nil))[0] == "31.5 g per serving · amount missing")
    }

    // MARK: what a looked-up food's row says (lookup 2.1, 2.3)

    @Test func theRowsFigureIsTheRoundedTotalOrSaysWhatItIsFor() {
        let amount = MatchedAmount(grams: 80, isStated: true, source: nil)
        #expect(MealText.figure(match(.per100Grams(47.8), amount)) == "38 g carbs")
        #expect(MealText.figure(match(.per100Grams(47.8), nil)) == "47.8 g per 100 g")
        #expect(MealText.figure(match(.perServing(31.5), nil)) == "31.5 g per serving")
    }

    @Test func theRowsAmountSaysAUsualServingOnlyWhereNoneWasStated() {
        #expect(MealText.portion(MatchedAmount(grams: 200, isStated: true, source: Self.portion)) == "200 g")
        #expect(MealText.portion(MatchedAmount(grams: 100, isStated: false, source: Self.portion)) == "100 g · usual serving")
        #expect(MealText.portion(MatchedAmount(grams: nil, isStated: false, source: Self.quickAdd)) == "1 serving")
        #expect(MealText.portion(MatchedAmount(servings: 2.5, grams: nil, isStated: true, source: Self.quickAdd)) == "2.5 servings")
        #expect(MealText.portion(nil) == "amount missing")
    }
}
