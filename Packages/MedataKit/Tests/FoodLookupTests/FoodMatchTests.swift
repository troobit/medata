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

    @Test func proteinAndFatForTheSameAmount() throws {
        let amount = MatchedAmount(grams: 30, isStated: true, source: nil)
        let match = FoodMatch(
            food: "Cheddar", figure: .per100Grams(0.1), protein: .per100Grams(25.4), fat: .per100Grams(34.9), source: table, amount: amount
        )
        #expect(abs(try #require(match.fat) - 10.47) < 1e-9)
        #expect(abs(try #require(match.protein) - 7.62) < 1e-9)
        #expect(FoodMatch(food: "Muffin", figure: .per100Grams(47.8), source: table, amount: amount).fat == nil)
    }

    /// A pint of stout: 568 ml × 1.01 g per ml, then grams × the figure as any other (1.3).
    @Test func aVolumeIsWorkedOutFromItsGrams() throws {
        let amount = MatchedAmount(grams: 568 * 1.01, isStated: true, source: table, millilitres: 568)
        let match = FoodMatch(food: "Stout", figure: .per100Grams(3.2), source: table, amount: amount)
        #expect(abs(try #require(match.carbohydrate) - 18.35776) < 1e-9)
    }
}
