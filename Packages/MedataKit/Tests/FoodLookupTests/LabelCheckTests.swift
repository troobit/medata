import Estimation
import Foundation
import Testing
@testable import FoodLookup

/// The lookup against the labels of foods the user eats (lookup 5.1), from the phone's sources alone.
/// `label_check.json` holds the foods; until it says it is complete the count is only printed.
struct LabelCheckTests {
    /// The count reached with the user's foods, raised by hand, so that no change lowers it unseen.
    private static let phoneOnlyFloor = 0

    @Test func thePhoneAloneAgainstTheLabels() async throws {
        let check = try LabelCheck.read()
        let store = TestDefaults()
        // No quick adds: one would answer with the label's own figure.
        let service = try FoodLookupService(
            presets: store.presets, index: FoodIndex(bundled.get().foods), settings: store.settings, online: [], places: nil
        )
        var results: [LabelCheck.Result] = []
        for food in check.foods {
            results.append(LabelCheck.Result(food, await service.answers(to: [food.question], at: food.place)[0]))
        }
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

/// The fixture and the report on it.
struct LabelCheck: Decodable {
    struct Food: Decodable {
        struct Amount: Decodable {
            var grams: Double?
            var count: Double?
            var unit: String?
        }

        /// What the user says, without its amount.
        var said: String
        var amount: Amount?
        var place: String?
        /// The product, and what of it the figure is for.
        var label: String
        var carbohydrate: Double
        /// Where the label was read.
        var page: String

        enum CodingKeys: String, CodingKey {
            case said, amount, place, label, page
            case carbohydrate = "label_carbohydrate_g"
        }

        var question: FoodQuestion {
            FoodQuestion(food: said, amount: amount.flatMap { amount in
                amount.grams.map(FoodAmount.grams) ?? amount.count.map { .count($0, of: amount.unit) }
            })
        }
    }

    struct Result {
        var food: Food
        var match: FoodMatch?
        var difference: Double?
        /// Why it is not within 10 g of the label, or nil where it is.
        var miss: String?

        init(_ food: Food, _ answer: FoodAnswer) {
            self.food = food
            switch answer {
            case .none:
                miss = "none"
            case .choice(let matches):
                miss = "choice"
                match = matches.first
            case .match(let match):
                self.match = match
                difference = match.carbohydrate.map { $0 - food.carbohydrate }
                miss = difference.map { abs($0) <= 10 ? nil : "too far" } ?? "no amount"
            }
        }
    }

    var complete: Bool
    var foods: [Food]

    static func read() throws -> LabelCheck {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/label_check.json")
        return try JSONDecoder().decode(LabelCheck.self, from: Data(contentsOf: url))
    }

    /// A line for each food, then the count within 10 g and the average difference of those with a figure.
    static func report(_ results: [Result]) -> String {
        func grams(_ value: Double?) -> String { value.map { String(format: "%.1f g", $0) } ?? "-" }
        let rows = results.map { result in
            [
                result.food.said, result.match?.food ?? "-", result.match?.source.name ?? "-", grams(result.match?.amount?.grams),
                "found \(grams(result.match?.carbohydrate))", "label \(grams(result.food.carbohydrate))",
                "difference \(grams(result.difference))", result.miss ?? "within 10 g",
            ].joined(separator: " | ")
        }
        let differences = results.compactMap(\.difference).map(abs)
        let average = differences.isEmpty ? nil : differences.reduce(0, +) / Double(differences.count)
        return (rows + ["within 10 g: \(results.count { $0.miss == nil }) of \(results.count), average difference \(grams(average))"])
            .joined(separator: "\n")
    }
}
