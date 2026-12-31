import FoodLookup
import LabelCheck
import Testing

/// The lookup against the labels of foods the user eats (lookup 5.1), from the phone's sources alone.
/// `label_check.json` holds the foods; until it says it is complete the count is only printed. The check with the
/// online sources is `OnlineLabelCheckTests`.
struct LabelCheckTests {
    /// The count reached with the user's foods, raised by hand, so that no change lowers it unseen.
    private static let phoneOnlyFloor = 0

    @Test func thePhoneAloneAgainstTheLabels() async throws {
        let check = try LabelCheck.read()
        let results = try await LabelCheck.Runner().results(for: check.foods)
        print(LabelCheck.report(results))
        guard check.complete else { return }
        #expect(check.foods.count == 20)
        #expect(results.count { $0.miss == nil } >= Self.phoneOnlyFloor)
    }

    @Test func aMissSaysWhy() throws {
        let food = LabelCheck.Food(said: "bun", amount: nil, place: nil, label: "Bun", carbohydrate: 30, page: "https://example.com")
        func match(_ figure: Double, grams: Double? = 100) -> FoodMatch {
            let source = FoodSource(kind: .table, name: "Table")
            return FoodMatch(
                food: "Bun", figure: .per100Grams(figure), source: source,
                amount: grams.map { MatchedAmount(grams: $0, isStated: false, source: source) }
            )
        }
        func miss(_ answer: FoodAnswer) -> String? { LabelCheck.Result(food, answer).miss }
        #expect(miss(.match(match(40))) == nil)
        #expect(miss(.match(match(40.5))) == "too far")
        #expect(miss(.match(match(30, grams: nil))) == "no amount")
        #expect(miss(.choice([match(30), match(50)])) == "choice")
        #expect(miss(.none) == "none")
    }
}
