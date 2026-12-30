import Estimation
import Foundation
import Records
import Testing
@testable import FoodLookup

/// The quick adds as a source (lookup 2.2, 2.6, 3.1).
struct QuickAddSourceTests {
    private let adds = QuickAdds([
        Preset(name: "🥣 Weetbix", carbs: 37, protein: 6, fat: 2),
        Preset(name: "Chips", carbs: 40),
        Preset(name: "Chips and curry sauce", carbs: 70),
        Preset(name: "Cheese", carbs: 0, fat: 10),
    ])
    private var source: QuickAddSource { QuickAddSource(presets: adds.presets) }
    private let quickAdd = FoodSource(kind: .quickAdd, name: "Quick add")

    private func matches(_ food: String, _ asked: FoodAmount? = nil) -> [FoodMatch] {
        source.matches(FoodQuestion(food: food, amount: asked))
    }

    @Test func theWordsMatchExactlyAndALongerNameDoesNot() {
        #expect(matches("chips").map(\.food) == ["Chips"])
        #expect(matches("curry sauce and chips").map(\.food) == ["Chips and curry sauce"])
        #expect(matches("curry sauce").isEmpty)
        #expect(matches("weetbix chips").isEmpty)
    }

    @Test func anEmojiInTheNameIsNotAWord() {
        #expect(matches("weetbix").map(\.food) == ["🥣 Weetbix"])
    }

    @Test func aMatchIsTheQuickAddsFiguresForOneServing() throws {
        let match = try #require(matches("weetbix").first)
        #expect(match.figure == .perServing(37))
        #expect(match.proteinFigure == .perServing(6))
        #expect(match.fatFigure == .perServing(2))
        #expect(match.source == quickAdd)
        #expect(match.amount == MatchedAmount(servings: 1, grams: nil, isStated: false, source: quickAdd))
        #expect(match.carbohydrate == 37)
    }

    @Test func aCountMultipliesIt() throws {
        let match = try #require(matches("weetbix", .count(3, of: nil)).first)
        #expect(match.amount == MatchedAmount(servings: 3, grams: nil, isStated: true, source: quickAdd))
        #expect(match.carbohydrate == 111)
        #expect(match.fat == 6)
    }

    @Test(arguments: [FoodAmount.grams(80), .count(2, of: "bowl"), .count(1, of: "pint")])
    func aWeightOrANamedUnitPassesItBy(asked: FoodAmount) {
        #expect(matches("weetbix", asked).isEmpty)
    }

    @Test func aCountOfNothingHasNoAmount() throws {
        let match = try #require(matches("weetbix", .count(0, of: nil)).first)
        #expect(match.amount == nil)
        #expect(match.carbohydrate == nil)
    }

    @Test func noCarbohydrateWithFatIsMatchedWithItsFat() throws {
        let match = try #require(matches("cheese").first)
        #expect(match.carbohydrate == 0)
        #expect(match.fat == 10)
        #expect(match.protein == nil)
    }

    @Test func oneSavedAfterTheSourceWasMadeIsFound() throws {
        let source = source
        #expect(source.matches(FoodQuestion(food: "scone")).isEmpty)
        try adds.presets.save(Preset(name: "Scone", carbs: 45))
        #expect(source.matches(FoodQuestion(food: "scones")).map(\.food) == ["Scone"])
    }

    @Test func severalOfOneNameAreInThePresetsOrder() throws {
        try adds.presets.save(Preset(name: "chips", carbs: 55))
        #expect(matches("chips").map(\.food) == adds.presets.all().map(\.name).filter { $0.lowercased() == "chips" })
        #expect(matches("chips").count == 2)
    }

    @Test(arguments: ["", "  ", "a", "🥣"])
    func noWordsMatchNothing(food: String) throws {
        try adds.presets.save(Preset(name: "🍕", carbs: 60))
        #expect(matches(food).isEmpty)
    }
}

/// The food database as a source, over the bundled file (lookup 1.3, 2.3, 2.6, 3.1).
struct DatabaseSourceTests {
    private let source = DatabaseSource(index: bundledIndex)

    private func matches(_ food: String, _ asked: FoodAmount? = nil) -> [FoodMatch] {
        source.matches(FoodQuestion(food: food, amount: asked))
    }

    private let pint = FoodAmount.count(1, of: "pint")

    @Test func aPintOfGuinnessIsEighteenGrams() throws {
        let match = try #require(matches("guinness", pint).first)
        #expect(matches("guinness", pint).count == 1)
        #expect(match.food == "Stout, Guinness")
        #expect(match.source == FoodSource(kind: .table, name: "CoFID 2021, 17-767"))
        #expect(match.amount?.millilitres == 568)
        #expect(match.amount?.source == FoodSource(kind: .table, name: "density of Beer"))
        #expect(MealState.whole(try #require(match.carbohydrate)) == 18)
    }

    @Test func aGlassOfMilkIsMilkAlone() throws {
        let found = matches("milk", .count(1, of: "glass"))
        #expect(found.map(\.food) == ["Milk"])
        #expect(found[0].amount?.grams == 200)
        #expect(found[0].amount?.millilitres == nil)
        #expect(MealState.whole(try #require(found[0].carbohydrate)) == 9)
    }

    @Test func aPintOfLagerIsSixFoods() {
        #expect(matches("lager", pint).count == 6)
    }

    @Test func aQuestionByVolumeMatchesNoSolid() {
        #expect(!matches("muffin").isEmpty)
        #expect(matches("muffin", pint).isEmpty)
        #expect(matches("orange juice", pint).map(\.food).allSatisfy { $0.hasPrefix("Orange juice") })
        #expect(matches("orange juice", pint).count == 2)
        #expect(matches("orange juice").count == 3)
    }

    @Test func noCarbohydrateIsAMatchOfZeroGrams() throws {
        let match = try #require(matches("water", .grams(200)).first)
        #expect(match.figure == .per100Grams(0))
        #expect(match.carbohydrate == 0)
    }

    @Test func proteinAndFatAreHeldWhereTheirSourceIsTheCarbohydrates() throws {
        let both = DatabaseSource(index: FoodIndex([food()]))
        let match = try #require(both.matches(FoodQuestion(food: "test food")).first)
        #expect(match.proteinFigure == .per100Grams(5))
        #expect(match.fatFigure == .per100Grams(10))

        let other = DatabaseSource(index: FoodIndex([food(proteinSource: "Another, 2")]))
        let part = try #require(other.matches(FoodQuestion(food: "test food")).first)
        #expect(part.proteinFigure == nil)
        #expect(part.fatFigure == .per100Grams(10))

        let neither = DatabaseSource(index: FoodIndex([food(fatSource: "Another, 2")]))
        #expect(try #require(neither.matches(FoodQuestion(food: "test food")).first).fatFigure == nil)
    }

    @Test func theMatchsSourceIsTheCarbohydratesText() throws {
        let match = try #require(matches("milk").first)
        #expect(match.source == FoodSource(kind: .table, name: "CoFID 2021, 12-313"))
    }
}
