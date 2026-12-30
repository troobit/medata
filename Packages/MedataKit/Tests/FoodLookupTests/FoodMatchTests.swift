import FoodLookup
import Testing

struct FoodMatchTests {
    private let table = FoodSource(kind: .table, name: "CoFID 2021")

    @Test func gramsTimesTheFigurePer100Grams() throws {
        let amount = MatchedAmount(grams: 80, isStated: false, source: table)
        let match = FoodMatch(food: "Muffin", figure: .per100Grams(47.8), source: table, amount: amount)
        #expect(abs(try #require(match.carbohydrate) - 38.24) < 1e-9)
    }

    @Test func servingsTimesTheFigureForAServing() {
        let amount = MatchedAmount(servings: 2, grams: nil, isStated: true, source: nil)
        #expect(FoodMatch(food: "Pie", figure: .perServing(31.5), source: table, amount: amount).carbohydrate == 63)
    }

    @Test func noFigureWithoutAnAmount() {
        #expect(FoodMatch(food: "Muffin", figure: .per100Grams(47.8), source: table, amount: nil).carbohydrate == nil)
    }
}
