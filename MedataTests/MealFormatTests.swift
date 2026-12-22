import Estimation
import Foundation
@testable import Medata
import Testing

/// How the review and meal detail write a meal's figures (estimation 5.2, 9.1, 9.4, 9.5, 10.8,
/// 10.14; `visual/pages/meal-review.md`). Rounding happens only here.
struct MealFormatTests {
    private let potato = Serving(unit: "potato", plural: "potatoes", grams: 90, step: 0.5)

    @Test func gramsAndVolumeAreToTheNearestWholeNumber() {
        #expect(MealFormat.grams(179.5) == "180 g")
        #expect(MealFormat.grams(179.49) == "179 g")
        #expect(MealFormat.volume(89.6) == "90 cm³")
        #expect(MealFormat.carbohydrate(47.4) == "47 g carbs")
        #expect(MealFormat.total(46.5) == "47 g carbs")
    }

    @Test func anAmountIsServingsToTheNearestHalfThenGrams() {
        #expect(MealFormat.amount(180, serving: potato) == "≈ 2 potatoes · 180 g")
        #expect(MealFormat.amount(200, serving: potato) == "≈ 2 potatoes · 200 g", "2.22 servings is 2")
        #expect(MealFormat.amount(205, serving: potato) == "≈ 2½ potatoes · 205 g", "2.28 servings is 2½")
        #expect(MealFormat.amount(90, serving: potato) == "≈ 1 potato · 90 g")
        #expect(MealFormat.amount(45, serving: potato) == "≈ ½ potato · 45 g")
        #expect(MealFormat.amount(0, serving: potato) == "≈ 0 potatoes · 0 g")
    }

    @Test func aFoodWithNoServingShowsGramsAlone() {
        #expect(MealFormat.amount(180.4, serving: nil) == "180 g")
    }

    @Test func theMassLineAddsFatWhileThereIsAFatTotal() {
        #expect(MealFormat.massLine(mass: 214.2, fat: 11.6) == "≈ 214 g on plate · 12 g fat")
        #expect(MealFormat.massLine(mass: 214.2, fat: nil) == "≈ 214 g on plate")
    }

    @Test func recordNamesTheTotalOrStandsAlone() {
        #expect(MealFormat.recordLabel(total: 47.4) == "Record 47 g")
        #expect(MealFormat.recordLabel(total: nil) == "Record")
    }

    @Test func aChangedAmountShowsTheEstimatedGrams() {
        #expect(MealFormat.estimated(160) == "estimated 160 g")
    }

    @Test func theCaptureLineGivesThePathTheMethodAndTheTime() throws {
        let time = try #require(ISO8601DateFormatter().date(from: "2026-08-25T14:32:00+01:00"))
        let dublin = try #require(TimeZone(identifier: "Europe/Dublin"))
        #expect(MealFormat.captureLine(path: .oneView, method: "depth", time: time, zone: dublin) == "1-VIEW · depth · 25 Aug 2026, 14:32")
        #expect(MealFormat.captureLine(path: .twoView, method: nil, time: time, zone: dublin) == "2-VIEW · 25 Aug 2026, 14:32")
    }

    // MARK: Save as quick-add (10.14)

    @Test func theQuickAddNameJoinsTheFirstTwoFoodsAndCountsTheRest() {
        #expect(QuickAddName.make(["Boiled potato"]) == "Boiled potato")
        #expect(QuickAddName.make(["Boiled potato", "Chicken"]) == "Boiled potato + Chicken")
        #expect(QuickAddName.make(["Boiled potato", "Chicken", "Peas"]) == "Boiled potato + Chicken +1")
        #expect(QuickAddName.make(["Boiled potato", "Chicken", "Peas", "Gravy"]) == "Boiled potato + Chicken +2")
    }

    @Test func eachNameIsCutAtItsFirstComma() {
        #expect(QuickAddName.make(["Chicken, roast, with skin", "Rice, white"]) == "Chicken + Rice")
    }

    @Test func aPresetTakesTheTotalShownWhileItIsOneTo999Grams() {
        #expect(QuickAddName.carbs(47.4) == 47)
        #expect(QuickAddName.carbs(0.6) == 1)
        #expect(QuickAddName.carbs(0.4) == nil, "0 g is below a preset's range")
        #expect(QuickAddName.carbs(999.4) == 999)
        #expect(QuickAddName.carbs(999.5) == nil)
        #expect(QuickAddName.carbs(nil) == nil)
    }
}
