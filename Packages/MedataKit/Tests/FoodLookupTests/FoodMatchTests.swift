import FoodLookup
import Foundation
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

    /// A pint of stout: 568 ml at 1.01 g per ml. The figure is for 100 g, so the millilitres never enter it (1.3).
    @Test func anAmountFromAVolumeIsWorkedOutFromItsGrams() throws {
        let amount = MatchedAmount(grams: 573.68, isStated: true, source: table, millilitres: 568)
        let match = FoodMatch(food: "Stout, Guinness", figure: .per100Grams(3.2), source: table, amount: amount)
        #expect(abs(try #require(match.carbohydrate) - 18.35776) < 1e-9)
        #expect(match.amount?.millilitres == 568)
        #expect(MatchedAmount(grams: 573.68, isStated: true, source: table).millilitres == nil)
    }

    @Test func aFigureByVolumeIsWorkedOutFromTheMillilitresAlone() throws {
        let pint = MatchedAmount(grams: nil, isStated: true, source: nil, millilitres: 568)
        let match = FoodMatch(food: "Lager", figure: .per100Millilitres(2.7), source: table, amount: pint)
        #expect(abs(try #require(match.carbohydrate) - 15.336) < 1e-9)
        let grams = MatchedAmount(grams: 568, isStated: true, source: nil)
        #expect(FoodMatch(food: "Lager", figure: .per100Millilitres(2.7), source: table, amount: grams).carbohydrate == nil)
    }

    @Test func alcoholForTheSameAmount() throws {
        let amount = MatchedAmount(grams: 574, isStated: true, source: table, millilitres: 568)
        let match = FoodMatch(food: "Stout, Guinness", figure: .per100Grams(3.2), alcohol: .per100Grams(3.3), source: table, amount: amount)
        #expect(abs(try #require(match.alcohol) - 18.942) < 1e-9)
        #expect(FoodMatch(food: "Milk", figure: .per100Grams(4.7), source: table, amount: amount).alcohol == nil)
        #expect(FoodMatch(food: "Stout", figure: .per100Grams(3.2), alcohol: .per100Grams(3.3), source: table, amount: nil).alcohol == nil)
    }

    // MARK: Where a figure was found (2.2, 2.7)

    @Test(arguments: [FoodSource.Kind.quickAdd, .table, .publisher, .model, .estimate])
    func aSourceEncodesAndDecodesUnchanged(kind: FoodSource.Kind) throws {
        let page = try #require(URL(string: "https://example.com/menu?dish=pie"))
        let read = Date(timeIntervalSince1970: 1_798_700_000)
        for source in [
            FoodSource(kind: kind, name: "Source"), FoodSource(kind: kind, name: "Source", page: page),
            FoodSource(kind: kind, name: "Source", read: read), FoodSource(kind: kind, name: "Source", page: page, read: read),
        ] {
            #expect(try JSONDecoder().decode(FoodSource.self, from: JSONEncoder().encode(source)) == source)
        }
    }

    @Test func aSourceWithNoTimeReadDecodesWithNone() throws {
        let source = try JSONDecoder().decode(FoodSource.self, from: Data(#"{"kind":"table","name":"CoFID 2021"}"#.utf8))
        #expect(source == table)
        #expect(source.read == nil)
    }
}
