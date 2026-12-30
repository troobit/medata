import Estimation
import FoodLookup
import Foundation
import Testing

/// The accuracy check against labels (lookup 5.1), from the phone's sources alone: the bundled food
/// database, no quick adds, which would answer with a label's own figure, and nothing online.
struct LabelCheckTests {
    /// The count within 10 g that the phone reaches once the file holds the user's 20 foods. Raised
    /// by hand to the count reached, so no later change to servings or matching can lower it unseen.
    static let phoneOnlyFloor = 0

    private struct Check: Decodable {
        var complete: Bool
        var foods: [Row]
    }

    private struct Row: Decodable {
        struct Amount: Decodable {
            var grams: Double?
            var count: Double?
            var unit: String?
        }

        var said: String
        var amount: Amount?
        var place: String?
        var label: String
        var labelCarbohydrate: Double
        var page: URL

        var question: FoodQuestion {
            let asked: FoodAmount? = amount.flatMap { amount in
                amount.grams.map(FoodAmount.grams) ?? amount.count.map { .count($0, of: amount.unit) }
            }
            return FoodQuestion(food: said, amount: asked)
        }

        enum CodingKeys: String, CodingKey {
            case said, amount, place, label, page
            case labelCarbohydrate = "label_carbohydrate_g"
        }
    }

    @Test func theFoodsAgainstTheirLabels() async throws {
        let file = try #require(Bundle.module.url(forResource: "label_check", withExtension: "json", subdirectory: "Fixtures"))
        let check = try JSONDecoder().decode(Check.self, from: Data(contentsOf: file))
        let adds = QuickAdds()
        let settingsSuite = "LabelCheckTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: settingsSuite))
        defer { defaults.removePersistentDomain(forName: settingsSuite) }
        let service = FoodLookupService(
            presets: adds.presets, index: bundledIndex, settings: LookupSettings.Store(defaults: defaults), online: [], places: nil
        )

        var within = 0
        var differences: [Double] = []
        for row in check.foods {
            let answer = await service.answers(to: [row.question], at: row.place)[0]
            var found = ""
            let miss: String
            switch answer {
            case .none:
                miss = "none"
            case .choice(let matches):
                miss = "choice"
                found = "\(matches.count) foods from \(matches[0].food)"
            case .match(let match):
                found = "\(match.food), \(match.source.name), grams \(match.amount?.grams.map { "\($0)" } ?? "-")"
                if let carbohydrate = match.carbohydrate {
                    let difference = abs(carbohydrate - row.labelCarbohydrate)
                    differences.append(difference)
                    found += String(format: ", carbohydrate %.1f, difference %.1f", carbohydrate, difference)
                    miss = difference <= 10 ? "" : "too far"
                } else {
                    miss = "no amount"
                }
            }
            if miss.isEmpty { within += 1 }
            print("label check: \(row.said) (\(row.label)): label \(row.labelCarbohydrate) | \(found)\(miss.isEmpty ? "" : " | miss: \(miss)")")
        }
        let average = differences.isEmpty ? "-" : String(format: "%.1f", differences.reduce(0, +) / Double(differences.count))
        print("label check: \(within) of \(check.foods.count) within 10 g; average difference \(average) g over \(differences.count)")

        guard check.complete else { return }
        #expect(check.foods.count == 20)
        #expect(within >= Self.phoneOnlyFloor)
    }
}
