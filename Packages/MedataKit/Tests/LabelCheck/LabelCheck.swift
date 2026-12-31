import Estimation
import FoodLookup
import Foundation
import Platform
import Records

/// The label check of lookup 5.1: its foods, their run through the lookup and the report on it, for the check on the
/// phone's sources and the one with the online sources.
package struct LabelCheck: Decodable {
    package struct Food: Decodable {
        package struct Amount: Decodable {
            package var grams: Double?
            package var count: Double?
            package var unit: String?
        }

        /// What the user says, without its amount.
        package var said: String
        package var amount: Amount?
        package var place: String?
        /// The product, and what of it the figure is for.
        package var label: String
        package var carbohydrate: Double
        /// Where the label was read.
        package var page: String

        package init(said: String, amount: Amount?, place: String?, label: String, carbohydrate: Double, page: String) {
            self.said = said
            self.amount = amount
            self.place = place
            self.label = label
            self.carbohydrate = carbohydrate
            self.page = page
        }

        enum CodingKeys: String, CodingKey {
            case said, amount, place, label, page
            case carbohydrate = "label_carbohydrate_g"
        }

        package var question: FoodQuestion {
            FoodQuestion(food: said, amount: amount.flatMap { amount in
                amount.grams.map(FoodAmount.grams) ?? amount.count.map { .count($0, of: amount.unit) }
            })
        }
    }

    package struct Result {
        package var food: Food
        package var match: FoodMatch?
        package var difference: Double?
        /// Why it is not within 10 g of the label, or nil where it is.
        package var miss: String?

        package init(_ food: Food, _ answer: FoodAnswer) {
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

    package var complete: Bool
    package var foods: [Food]

    package static func read() throws -> LabelCheck {
        try JSONDecoder().decode(LabelCheck.self, from: Data(contentsOf: file("../FoodLookupTests/Fixtures/label_check.json")))
    }

    /// The lookup as the app has it, over the food database and with no quick adds: one would answer with the label's
    /// own figure.
    package struct Runner {
        private let service: FoodLookupService

        /// With no online source, `Online lookup` is off.
        package init(online: [any OnlineFoodSource] = []) throws {
            let defaults = UserDefaults(suiteName: "LabelCheck")!
            defaults.removePersistentDomain(forName: "LabelCheck")
            let presets = Presets(defaults: defaults)
            presets.all().forEach { presets.delete($0.id) }
            let settings = LookupSettings.Store(defaults: defaults)
            settings.write(LookupSettings(online: !online.isEmpty))
            let database = try FoodDatabase.load(Data(contentsOf: LabelCheck.file("../../../../Medata/Resources/FoodDatabase.json")))
            // With no records: one would answer a food again with what it answered before.
            let directory = FileManager.default.temporaryDirectory.appending(path: "LabelCheck-\(UUID())")
            let storage = try Storage(directory: directory, schema: [EventLog.schema])
            service = FoodLookupService(
                presets: presets, index: FoodIndex(database.foods), eventLog: EventLog(storage: storage), reader: storage.database,
                settings: settings, online: online, places: nil
            )
        }

        package func result(for food: Food) async -> Result {
            Result(food, await service.answers(to: [food.question], at: food.place)[0])
        }

        package func results(for foods: [Food]) async -> [Result] {
            var results: [Result] = []
            for food in foods { results.append(await result(for: food)) }
            return results
        }
    }

    private static func file(_ path: String) -> URL {
        URL(filePath: #filePath).deletingLastPathComponent().appending(path: path)
    }

    /// A line for each food, then the count within 10 g and the average difference of those with a figure.
    package static func report(_ results: [Result]) -> String {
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
