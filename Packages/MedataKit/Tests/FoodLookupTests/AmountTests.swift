import Estimation
import Testing
@testable import FoodLookup

/// The amount a food is worked out for: one test for each row of the design's table (lookup 2.1, 2.3).
struct AmountTests {
    private let muffin = food(
        serving: Serving(unit: "muffin", plural: "muffins", gramsPerUnit: 57, step: 0.5, source: "Portions, Muffin"),
        usual: 100
    )
    private let stout = food(kind: .liquid, carbohydrate: 3.2, density: 1.01)

    private let usualSource = FoodSource(kind: .table, name: "Portions, Test")
    private let servingSource = FoodSource(kind: .table, name: "Portions, Muffin")
    private let densitySource = FoodSource(kind: .table, name: "density of Test")

    @Test func noAmountIsOneUsualServing() {
        #expect(amount(nil, of: muffin) == MatchedAmount(servings: 1, grams: 100, isStated: false, source: usualSource))
    }

    @Test func gramsAreAsTheUserSaidAndNameNoSource() {
        #expect(amount(.grams(80), of: muffin) == MatchedAmount(grams: 80, isStated: true, source: nil))
    }

    @Test func aCountIsOfUsualServings() {
        #expect(amount(.count(2, of: nil), of: muffin) == MatchedAmount(servings: 2, grams: 200, isStated: true, source: usualSource))
    }

    @Test(arguments: ["muffin", "muffins", "Muffins"])
    func aCountOfTheServingsUnitIsByItsWeight(unit: String) {
        #expect(amount(.count(2, of: unit), of: muffin) == MatchedAmount(servings: 2, grams: 114, isStated: true, source: servingSource))
    }

    @Test(arguments: [
        ("ml", 1.0), ("millilitre", 1), ("millilitres", 1), ("l", 1000), ("litre", 1000), ("litres", 1000),
        ("pint", 568), ("pints", 568), ("half pint", 284), ("half pints", 284),
    ])
    func aVolumeOfADrinkIsByItsDensity(unit: String, millilitres: Double) {
        let expected = MatchedAmount(
            servings: 1, grams: 2 * millilitres * 1.01, isStated: true, source: densitySource, millilitres: 2 * millilitres
        )
        #expect(amount(.count(2, of: unit), of: stout) == expected)
    }

    @Test func theServingsUnitIsTriedBeforeAVolume() {
        let drink = food(
            kind: .liquid, serving: Serving(unit: "pint", plural: "pints", gramsPerUnit: 500, step: 1, source: "Portions, Muffin")
        )
        #expect(amount(.count(1, of: "pint"), of: drink) == MatchedAmount(servings: 1, grams: 500, isStated: true, source: servingSource))
    }

    @Test(arguments: ["pint", "ml"])
    func aVolumeOfASolidIsMissing(unit: String) {
        #expect(amount(.count(1, of: unit), of: muffin) == nil)
    }

    @Test(arguments: ["slice", "glass", "cup", "us pint", ""])
    func anotherUnitIsMissing(unit: String) {
        #expect(amount(.count(1, of: unit), of: stout) == nil)
        #expect(amount(.count(1, of: unit), of: muffin) == nil)
    }

    @Test func withoutAUsualServingThereIsNoAmountUnlessItIsStated() {
        let bare = food()
        #expect(amount(nil, of: bare) == nil)
        #expect(amount(.count(2, of: nil), of: bare) == nil)
        #expect(amount(.grams(30), of: bare)?.grams == 30)
    }

    @Test(arguments: [
        FoodAmount.grams(0), .grams(-5), .grams(.nan), .count(0, of: nil), .count(-1, of: "muffin"), .count(0, of: "pint"),
    ])
    func zeroOrLessIsMissing(asked: FoodAmount) {
        #expect(amount(asked, of: muffin) == nil)
        #expect(amount(asked, of: stout) == nil)
    }
}
