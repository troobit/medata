import Estimation
import Foundation
import Records
import Testing
@testable import FoodLookup

/// How much of a food is worked out (lookup 1.1, 1.3, 2.1 to 2.3).
struct AmountTests {
    private let loaf = Food.test("Loaf", serving: .test("slice", "slices", 36), usual: 90)
    private let potato = Food.test("Boiled potato", serving: .test("potato", "potatoes", 58), usual: 181)

    private func table(_ name: String) -> FoodSource { FoodSource(kind: .table, name: name) }

    @Test func noAmountIsOneUsualServing() {
        #expect(amount(nil, of: loaf) == MatchedAmount(grams: 90, isStated: false, source: table("Portions, usual")))
        #expect(amount(nil, of: .test("Rice")) == nil)
    }

    @Test func gramsAreTheUsersAndHaveNoSource() {
        #expect(amount(.grams(40), of: loaf) == MatchedAmount(grams: 40, isStated: true, source: nil))
    }

    /// Two boiled potatoes are two potatoes, not two servings of three.
    @Test func aCountOfAFoodThatComesInPiecesIsOfItsPieces() {
        #expect(amount(.count(2, of: nil), of: potato)
            == MatchedAmount(servings: 2, grams: 116, isStated: true, source: table("Portions, potato")))
    }

    @Test func anotherCountIsOfTheUsualServing() {
        #expect(amount(.count(2, of: nil), of: loaf)
            == MatchedAmount(servings: 2, grams: 180, isStated: true, source: table("Portions, usual")))
    }

    /// Two pizzas are not two half pizzas.
    @Test func aUnitWithAWordTheNameLacksIsNotThePiece() {
        #expect(amount(.count(2, of: nil), of: .test("Pizza", serving: .test("half pizza", "half pizzas", 155))) == nil)
    }

    @Test(arguments: ["slice", "slices", "Slices"])
    func aNamedUnitIsTheServingsOwn(unit: String) {
        #expect(amount(.count(2, of: unit), of: loaf)
            == MatchedAmount(servings: 2, grams: 72, isStated: true, source: table("Portions, slice")))
    }

    @Test(arguments: ["spoon", "glass", "", "a"])
    func anotherUnitIsAMissingAmount(unit: String) {
        #expect(amount(.count(2, of: unit), of: loaf) == nil)
    }

    @Test(arguments: [0, -1, Double.nan, .infinity])
    func nothingOrLessIsAMissingAmount(value: Double) {
        let drink = Food.test("Beer", kind: .liquid, usual: 300)
        for asked in [FoodAmount.grams(value), .count(value, of: nil), .count(value, of: "slice"), .count(value, of: "pint")] {
            #expect(amount(asked, of: loaf) == nil)
            #expect(amount(asked, of: drink) == nil)
        }
    }

    // MARK: Volumes (1.3)

    @Test(arguments: [
        ("ml", 200, 200), ("millilitres", 200, 200), ("l", 2, 2000), ("litre", 1, 1000), ("litres", 0.5, 500), ("pint", 1, 568),
        ("pints", 2, 1136), ("half pint", 1, 284), ("half a pint", 1, 284), ("pint", 0.5, 284),
    ] as [(String, Double, Double)])
    func aVolumeOfADrinkIsItsDensitys(unit: String, count: Double, millilitres: Double) throws {
        let found = try #require(amount(.count(count, of: unit), of: .test("Beer", kind: .liquid, density: 1.5, usual: 300)))
        #expect(found == MatchedAmount(grams: millilitres * 1.5, isStated: true, source: table("Densities, 1"), millilitres: millilitres))
    }

    @Test(arguments: ["ml", "litre", "pint", "half pint"])
    func aVolumeOfASolidIsMissing(unit: String) {
        #expect(amount(.count(1, of: unit), of: loaf) == nil)
    }

    @Test func theServingsUnitIsTriedBeforeAVolume() {
        let beer = Food.test("Beer", kind: .liquid, density: 1.5, serving: .test("pint", "pints", 570))
        #expect(amount(.count(1, of: "pint"), of: beer) == MatchedAmount(grams: 570, isStated: true, source: table("Portions, pint")))
    }

    // MARK: Online foods

    private let label = FoodSource(kind: .publisher, name: "Maker, label")

    private func online(_ figure: NutrientFigure, serving: Double?) -> OnlineFood {
        OnlineFood(name: "Pie", source: label, figure: figure, servingGrams: serving)
    }

    @Test func anOnlineFoodsServingIsItsUsualOne() {
        let pie = online(.per100Grams(20), serving: 250)
        #expect(amount(nil, of: pie) == MatchedAmount(grams: 250, isStated: false, source: label))
        #expect(amount(.count(2, of: nil), of: pie) == MatchedAmount(servings: 2, grams: 500, isStated: true, source: label))
        #expect(amount(.grams(100), of: pie) == MatchedAmount(grams: 100, isStated: true, source: nil))
        for asked in [FoodAmount.count(1, of: "slice"), .count(1, of: "pint"), .count(0, of: nil), .grams(0)] {
            #expect(amount(asked, of: pie) == nil)
        }
        #expect(amount(nil, of: online(.per100Grams(20), serving: nil)) == nil)
        #expect(amount(nil, of: online(.per100Grams(20), serving: 0)) == nil)
    }

    @Test func aFigureForAServingNeedsNoWeight() {
        let pie = online(.perServing(60), serving: nil)
        #expect(amount(nil, of: pie) == MatchedAmount(grams: nil, isStated: false, source: label))
        #expect(amount(.count(2, of: nil), of: pie) == MatchedAmount(servings: 2, grams: nil, isStated: true, source: label))
    }

    /// 100 g of a 400 g dish of 60 g is 15 g and not the dish's 60 g; with no weight it cannot be told.
    @Test func gramsOfAFoodWithAFigureForAServingAreAPartOfTheServing() {
        let match = FoodMatch(
            food: "Pie", figure: .perServing(60), source: label, amount: amount(.grams(100), of: online(.perServing(60), serving: 400))
        )
        #expect(match.carbohydrate == 15)
        #expect(match.amount?.grams == 100)
        #expect(amount(.grams(100), of: online(.perServing(60), serving: nil)) == nil)
    }
}

/// The user's quick adds as a source (lookup 3.1).
struct QuickAddSourceTests {
    private let store = TestDefaults()
    private var source: QuickAddSource { QuickAddSource(presets: store.presets) }

    @Test func theExactWordsMatchAndALongerNameDoesNot() throws {
        try store.presets.save(Preset(name: "🥣 Weetbix", carbs: 37))
        try store.presets.save(Preset(name: "Weetbix with honey", carbs: 60))
        #expect(source.matches(FoodQuestion(food: "weetbix")).map(\.food) == ["🥣 Weetbix"])
        #expect(source.matches(FoodQuestion(food: "honey")).isEmpty)
        #expect(source.matches(FoodQuestion(food: "the")).isEmpty)
    }

    @Test func aCountIsOfServings() throws {
        try store.presets.save(Preset(name: "A pint", carbs: 17))
        let one = try #require(source.matches(FoodQuestion(food: "pint")).first)
        let two = try #require(source.matches(FoodQuestion(food: "pints", amount: .count(2, of: nil))).first)
        let quickAdd = FoodSource(kind: .quickAdd, name: "Quick add")
        #expect(one.source == quickAdd)
        #expect(one.amount == MatchedAmount(grams: nil, isStated: false, source: quickAdd))
        #expect(two.amount == MatchedAmount(servings: 2, grams: nil, isStated: true, source: quickAdd))
        #expect(one.carbohydrate == 17)
        #expect(two.carbohydrate == 34)
        #expect(try #require(source.matches(FoodQuestion(food: "pint", amount: .count(0, of: nil))).first).carbohydrate == nil)
    }

    @Test func itsStandardDrinksAreTenGramsOfAlcoholEach() throws {
        try store.presets.save(Preset(name: "Pint of cider", carbs: 17, alcohol: 2.2))
        try store.presets.save(Preset(name: "Toast", carbs: 30))
        let one = try #require(source.matches(FoodQuestion(food: "pint of cider")).first)
        #expect(one.alcoholFigure == .perServing(22))
        #expect(one.alcohol == 22)
        #expect(try #require(source.matches(FoodQuestion(food: "toast")).first).alcohol == nil)
    }

    @Test func gramsAndANamedUnitPassItBy() throws {
        try store.presets.save(Preset(name: "Chips", carbs: 40))
        #expect(source.matches(FoodQuestion(food: "chips", amount: .grams(100))).isEmpty)
        #expect(source.matches(FoodQuestion(food: "chips", amount: .count(1, of: "scoop"))).isEmpty)
    }

    @Test func noCarbohydrateWithFatIsMatchedWithItsFat() throws {
        try store.presets.save(Preset(name: "Cheese", carbs: 0, fat: 10))
        let match = try #require(source.matches(FoodQuestion(food: "cheese", amount: .count(2, of: nil))).first)
        #expect(match.carbohydrate == 0)
        #expect(match.fat == 20)
        #expect(match.protein == nil)
    }

    @Test func oneSavedAfterTheSourceWasMadeIsFoundInTheListsOrder() throws {
        let source = source
        try store.presets.save(Preset(name: "Toast", carbs: 30))
        try store.presets.save(Preset(name: "Toast!", carbs: 15))
        let found = source.matches(FoodQuestion(food: "toast")).map(\.food)
        #expect(found.count == 2)
        #expect(found == store.presets.all().map(\.name))
    }
}

/// The food database as a source (lookup 1.3, 2.6, 3.1).
struct DatabaseSourceTests {
    private func matches(_ food: String, _ amount: FoodAmount? = nil, in foods: [Food]? = nil) throws -> [FoodMatch] {
        try DatabaseSource(index: FoodIndex(foods ?? bundled.get().foods)).matches(FoodQuestion(food: food, amount: amount))
    }

    @Test func noCarbohydrateIsAMatchOfZero() throws {
        let match = try #require(matches("egg", in: [.test("Egg", carbohydrate: 0, usual: 50)]).first)
        #expect(match.carbohydrate == 0)
        #expect(match.protein == 4)
        #expect(match.fat == 10)
        #expect(match.source == FoodSource(kind: .table, name: "Table, 1, as monosaccharide"))
    }

    /// A drink with alcohol whose table gives a trace of carbohydrate is not answered from it, and any other 0 is (2.9).
    @Test func aMarkedTraceIsNoMatchAndNoOtherZeroIsLeftOut() throws {
        let marked = Food.test("Lager, plain", kind: .liquid, carbohydrate: 0, trace: true)
        #expect(try matches("lager", in: [marked]).isEmpty)
        // Nor does a solid with the word stand in for it.
        #expect(try matches("lager", .count(1, of: "pint"), in: [marked, .test("Lager cake")]).isEmpty)
        #expect(try matches("lager, standard").isEmpty)
        let brie = try #require(matches("cheese, brie", .grams(30)).first)
        #expect(brie.carbohydrate == 0)
        #expect(try #require(brie.protein) > 6 && #require(brie.fat) > 8)
        #expect(brie.alcohol == nil)
    }

    @Test func proteinOfAnotherRecordIsLeftOut() throws {
        let match = try #require(matches("egg", in: [.test("Egg", proteinSource: "Table, 2", usual: 50)]).first)
        #expect(match.protein == nil)
        #expect(match.fat == 10)
    }

    @Test func aPintOfGuinness() throws {
        let found = try matches("Guinness", .count(1, of: "pint"))
        #expect(found.map(\.food) == ["Stout, Guinness"])
        let match = try #require(found.first)
        #expect(MealState.whole(try #require(match.carbohydrate)) == 18)
        #expect(abs(try #require(match.alcohol) - 18.9) < 0.05)
        #expect(match.source.name == "CoFID 2021, 17-767, as monosaccharide")
        #expect(match.amount?.source?.name == "density of Beer")
        #expect(match.amount?.millilitres == 568)
    }

    @Test func aGlassOfMilk() throws {
        let found = try matches("milk", .count(1, of: "glass"))
        #expect(found.map(\.food) == ["Milk"])
        #expect(found.first?.amount?.grams == 200)
        #expect(MealState.whole(try #require(found.first?.carbohydrate)) == 9)
    }

    @Test func aPintOfLagerIsTheDrinksTheTableHasAFigureFor() throws {
        #expect(try matches("lager", .count(1, of: "pint")).map(\.food)
            == ["Lager, alcohol-free", "Lager, extra strong", "Lager, low alcohol", "Shandy, 50% lager, homemade"])
    }

    @Test func aVolumeIsOfTheDrinksWhereThereAreAny() throws {
        let foods = [Food.test("Tomato soup", kind: .liquid), .test("Tomato, raw")]
        #expect(try matches("tomato", .count(200, of: "ml"), in: foods).map(\.food) == ["Tomato soup"])
        #expect(try matches("tomato", .count(1, of: "bowl"), in: foods).count == 2)
    }

    /// The food is found, for 100 g, and what is missing is its amount (1.3, 2.3).
    @Test func aVolumeOfAFoodThatIsNoDrinkIsAMissingAmount() throws {
        let match = try #require(matches("rice", .count(1, of: "pint"), in: [.test("Rice", usual: 180)]).first)
        #expect(match.figure == .per100Grams(50))
        #expect(match.amount == nil)
        #expect(match.carbohydrate == nil)
        #expect(try !matches("chips", .count(1, of: "pint")).isEmpty)
    }
}
