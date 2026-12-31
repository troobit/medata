@testable import Estimation
import FoodLookup
import Foundation
@testable import Medata
import Records
import Testing

/// A looked-up food's amount and working (lookup 2.1, 2.3, 2.5).
@MainActor
struct FoodWorkingTests {
    private let table = FoodSource(kind: .table, name: "CoFID 2021, 11-862")
    private let serving = FoodSource(kind: .table, name: "Irish Food Portion Sizes Database 2013, Muffins")

    private func match(_ figure: NutrientFigure, _ amount: MatchedAmount?, source: FoodSource? = nil) -> FoodMatch {
        FoodMatch(food: "Muffins", figure: figure, source: source ?? table, amount: amount)
    }

    @Test func gramsTheUserSaidAreOneLineAndItsSource() {
        let match = match(.per100Grams(47.8), MatchedAmount(grams: 80, isStated: true, source: nil))
        #expect(MealText.working(match) == ["80 g × 47.8 g per 100 g = 38 g", "CoFID 2021, 11-862"])
        #expect(MealText.amount(match) == "80 g")
    }

    @Test func aServingsLineComesFirstWithItsOwnSource() {
        let match = match(.per100Grams(47.8), MatchedAmount(servings: 2, grams: 200, isStated: true, source: serving))
        #expect(MealText.working(match) == [
            "2 × 100 g = 200 g", "Irish Food Portion Sizes Database 2013, Muffins",
            "200 g × 47.8 g per 100 g = 96 g", "CoFID 2021, 11-862",
        ])
    }

    @Test func aUsualServingIsNamedOnlyWhereNoAmountWasSaid() {
        #expect(MealText.amount(match(.per100Grams(47.8), MatchedAmount(grams: 100, isStated: false, source: serving))) == "100 g · usual serving")
        #expect(MealText.amount(match(.per100Grams(47.8), MatchedAmount(grams: 100, isStated: true, source: serving))) == "100 g")
    }

    @Test func aVolumeShowsItsDensityAndTheDensitysSource() {
        let density = FoodSource(kind: .table, name: "density of Beer")
        let match = match(.per100Grams(3.2), MatchedAmount(grams: 568 * 1.01, isStated: true, source: density, millilitres: 568))
        #expect(MealText.working(match) == [
            "568 ml × 1.01 g per ml = 574 g", "density of Beer", "574 g × 3.2 g per 100 g = 18 g", "CoFID 2021, 11-862",
        ])
        #expect(MealText.amount(match) == "574 g")
    }

    /// A drink labelled by volume needs no density.
    @Test func aFigureByVolumeIsMultipliedByTheMillilitres() {
        let label = FoodSource(kind: .publisher, name: "Brewer, label on Open Food Facts")
        let pint = match(.per100Millilitres(2.7), MatchedAmount(grams: nil, isStated: true, source: nil, millilitres: 568), source: label)
        #expect(MealText.working(pint) == ["568 ml × 2.7 g per 100 ml = 15 g", "Brewer, label on Open Food Facts"])
        #expect(MealText.amount(pint) == "568 ml")
        let cans = match(
            .per100Millilitres(10.6), MatchedAmount(servings: 2, grams: nil, isStated: true, source: label, millilitres: 660), source: label
        )
        #expect(MealText.working(cans) == [
            "2 × 330 ml = 660 ml", "Brewer, label on Open Food Facts", "660 ml × 10.6 g per 100 ml = 70 g", "Brewer, label on Open Food Facts",
        ])
        #expect(MealText.working(match(.per100Millilitres(2.7), nil)) == ["2.7 g per 100 ml · amount missing", "CoFID 2021, 11-862"])
    }

    @Test func aFigureForAServingIsMultipliedByTheCount() {
        let quickAdd = FoodSource(kind: .quickAdd, name: "Quick add")
        let match = match(.perServing(31.5), MatchedAmount(servings: 2, grams: nil, isStated: true, source: quickAdd), source: quickAdd)
        #expect(MealText.working(match) == ["2 × 31.5 g per serving = 63 g", "Quick add"])
        #expect(MealText.amount(match) == "2 servings")
        let one = self.match(.perServing(30), MatchedAmount(grams: nil, isStated: false, source: quickAdd), source: quickAdd)
        #expect(MealText.amount(one) == "usual serving")
        let said = self.match(.perServing(30), MatchedAmount(grams: nil, isStated: true, source: quickAdd), source: quickAdd)
        #expect(MealText.amount(said) == "1 serving")
    }

    /// 100 g of a 400 g dish is a quarter of its figure, never all of it (Q32).
    @Test func gramsOfADishAreAPartOfItsServing() {
        let match = match(.perServing(60), MatchedAmount(servings: 0.25, grams: 100, isStated: true, source: serving))
        #expect(MealText.working(match) == [
            "0.25 × 400 g = 100 g", "Irish Food Portion Sizes Database 2013, Muffins", "0.25 × 60 g per serving = 15 g", "CoFID 2021, 11-862",
        ])
    }

    @Test func aMissingAmountIsSaidBesideTheFigureAndGivesNoTotal() {
        #expect(MealText.working(match(.per100Grams(47.8), nil)) == ["47.8 g per 100 g · amount missing", "CoFID 2021, 11-862"])
        #expect(MealText.amount(match(.per100Grams(47.8), nil)) == "47.8 g per 100 g · amount missing")
        #expect(MealText.working(match(.perServing(60), nil)) == ["60 g per serving · amount missing", "CoFID 2021, 11-862"])
    }

    @Test func figuresHaveNoTrailingZerosAndOnlyTheResultIsRounded() {
        let match = match(.per100Grams(45.5 - 0.1 - 0.2), MatchedAmount(servings: 3, grams: 112.5, isStated: true, source: serving))
        #expect(MealText.working(match).first == "3 × 37.5 g = 112.5 g")
        #expect(MealText.working(match)[2] == "112.5 g × 45.2 g per 100 g = 51 g")
        for figure in [0, 47.4, 47.5, 48.75] {
            let match = self.match(.per100Grams(figure), MatchedAmount(grams: 100, isStated: true, source: nil))
            #expect(MealText.working(match)[0].hasSuffix("= \(MealState.whole(figure)) g"))
        }
    }
}

/// What the review and meal detail read of a meal (estimation 5.2, 9.1, 9.4, 9.5, 10.14, 11.1).
@MainActor
struct MealTextTests {
    private let potato = Serving(unit: "potato", plural: "potatoes", gramsPerUnit: 90, step: 0.5, source: "a table, a record")

    @Test func gramsAndVolumeAreRoundedToTheNearestWholeNumber() {
        #expect(MealText.grams(179.5) == "180 g")
        #expect(MealText.grams(179.49) == "179 g")
        #expect(MealText.volume(89.6) == "90 cm³")
        #expect(MealText.total(46.7) == "47 g carbs")
    }

    /// One rounding for a meal and a looked-up food (lookup 2.5).
    @Test(arguments: [0, 0.4, 0.5, 37.5, 38.24, 999.5])
    func wholeGramsAreRoundedAsTheMealRoundsThem(grams: Double) {
        #expect(MealText.whole(grams) == MealState.whole(grams))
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

    // MARK: The line said of a looked-up food (voice 2.1, 2.2)

    private func muffin(grams: Double?, stated: Bool) -> FoodMatch {
        let table = FoodSource(kind: .table, name: "CoFID 2021")
        return FoodMatch(
            food: "Muffin", figure: grams == nil ? .perServing(48) : .per100Grams(47.5), source: table,
            amount: MatchedAmount(grams: grams, isStated: stated, source: stated ? nil : table)
        )
    }

    @Test func aFoodWithItsAmountSaidIsSpokenWithItsWeightItsCarbohydrateAndItsSource() {
        #expect(MealText.spoken(muffin(grams: 160, stated: true), carbohydrate: 76) == "Muffin, 160 g: 76 g carbohydrate, CoFID 2021")
    }

    @Test func aFoodWithNoAmountSaidIsSpokenAsItsUsualServing() {
        #expect(
            MealText.spoken(muffin(grams: 100, stated: false), carbohydrate: 48) == "Muffin, 100 g (usual serving): 48 g carbohydrate, CoFID 2021"
        )
    }

    @Test func aFoodWhoseSourceGivesNoWeightIsSpokenWithoutOne() {
        #expect(MealText.spoken(muffin(grams: nil, stated: false), carbohydrate: 48) == "Muffin (usual serving): 48 g carbohydrate, CoFID 2021")
        #expect(MealText.spoken(muffin(grams: nil, stated: true), carbohydrate: 96) == "Muffin: 96 g carbohydrate, CoFID 2021")
    }
}
