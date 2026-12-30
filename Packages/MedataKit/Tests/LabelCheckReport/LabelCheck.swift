import FoodLookup
import Foundation

/// The accuracy check against labels (lookup 5.1): the foods of `label_check.json` and the report of
/// what a lookup gives for each. Both runs of the check print this, so their counts compare.
public struct LabelCheck: Decodable, Sendable {
    /// False until the file holds the user's 20 foods.
    public var complete: Bool
    public var foods: [Row]

    public struct Row: Decodable, Sendable {
        struct Amount: Decodable, Sendable {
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

    /// `Tests/FoodLookupTests/Fixtures/label_check.json`.
    public static func read() throws -> LabelCheck {
        let file = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../FoodLookupTests/Fixtures/label_check.json")
        return try JSONDecoder().decode(LabelCheck.self, from: Data(contentsOf: file))
    }

    /// Looks each row up, prints what it gave, and returns how many came within 10 g of the label. A
    /// choice, a missing amount and no food are misses. `after` adds lines of its own under a row.
    public func report(
        _ name: String = "label check", by service: any FoodLookingUp, after: @Sendable () async -> Void = {}
    ) async -> Int {
        var within = 0
        var differences: [Double] = []
        for row in foods {
            let answer = await service.answers(to: [row.question], at: row.place)[0]
            var found = ""
            let miss: String
            switch answer {
            case .none:
                miss = "none"
            case .choice(let matches):
                miss = "choice"
                found = "\(matches.count) foods from \(matches[0].food), \(matches[0].source.name)"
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
            print("\(name): \(row.said) (\(row.label)): label \(row.labelCarbohydrate) | \(found)\(miss.isEmpty ? "" : " | miss: \(miss)")")
            await after()
        }
        let average = differences.isEmpty ? "-" : String(format: "%.1f", differences.reduce(0, +) / Double(differences.count))
        print("\(name): \(within) of \(foods.count) within 10 g; average difference \(average) g over \(differences.count)")
        return within
    }
}
