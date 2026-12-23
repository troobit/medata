import Estimation
import Foundation
import TabularData

/// The food database's source tables, `Tools/food_db/sources/` (training design, Food database sources).
struct SourceTables {
    var composition: [CompositionRow]
    var densities: [DensityRow]
    var servings: [ServingRow]

    init(folder: URL) throws {
        composition = try Self.rows(of: "composition.csv", in: folder).map(CompositionRow.init)
        densities = try Self.rows(of: "densities.csv", in: folder).map(DensityRow.init)
        servings = try Self.rows(of: "servings.csv", in: folder).map(ServingRow.init)
        try Self.checkFoods(composition.map(\.food), in: "composition.csv", needsAll: true)
        try Self.checkFoods(densities.map(\.food), in: "densities.csv", needsAll: true)
        try Self.checkFoods(servings.map(\.food), in: "servings.csv", needsAll: false)
    }

    /// 7.11: the foods a file names are the estimator's; all of them where it `needsAll`.
    static func checkFoods(_ foods: [String], in file: String, needsAll: Bool) throws {
        let list = FoodList.foods.map(\.key)
        let absent = needsAll ? list.filter { !foods.contains($0) } : []
        let extra = Set(foods).subtracting(list).sorted()
        guard !absent.isEmpty || !extra.isEmpty else { return }
        let parts = [("no", absent), ("not in the list:", extra)].filter { !$0.1.isEmpty }.map { "\($0.0) \($0.1.joined(separator: ", "))" }
        throw Refusal("\(file): its foods are not the food list's: \(parts.joined(separator: "; "))")
    }

    /// Every column is read as text: left to itself, `TabularData` gives each column the type its values look like.
    private static func rows(of name: String, in folder: URL) throws -> [Row] {
        let data = try Data(contentsOf: folder.appending(path: name))
        let header = String(decoding: data.prefix { $0 != UInt8(ascii: "\n") }, as: UTF8.self).split(separator: ",").map(String.init)
        let frame = try DataFrame(csvData: data, types: Dictionary(uniqueKeysWithValues: header.map { ($0, .string) }))
        return frame.rows.map { row in
            Row(table: name, cells: Dictionary(uniqueKeysWithValues: header.compactMap { column in (row[column] as? String).map { (column, $0) } }))
        }
    }

    /// One row, holding the cells that are not empty by their columns.
    struct Row {
        var table: String
        var cells: [String: String]

        func text(_ column: String) throws -> String {
            guard let text = cells[column] else { throw Refusal("\(table): \(cells["food"] ?? "a row") has no \(column)") }
            return text
        }

        func number(_ column: String) throws -> Double? {
            guard let text = cells[column] else { return nil }
            guard let number = Double(text) else { throw Refusal("\(table): \(cells["food"] ?? "a row"): \(column) is \(text)") }
            return number
        }
    }
}

/// A value per 100 g, by its column.
enum Nutrient: String, CaseIterable {
    case energy = "energy_kj"
    case carbohydrate = "carbohydrate_g"
    case protein = "protein_g"
    case fat = "fat_g"
    case fibre = "fibre_g"
}

/// One source's record of a food's composition.
struct CompositionRow {
    /// Where composition comes from, first to last (estimation 5.4). FoodData Central is two of them.
    enum Source: Int, CaseIterable {
        case cofid, afcd, foundationFoods, srLegacy, openFoodFacts

        init?(dataset: String, record: String) {
            switch dataset {
            case "cofid": self = .cofid
            case "afcd": self = .afcd
            case "usda_fdc" where record.hasPrefix("Foundation Foods "): self = .foundationFoods
            case "usda_fdc" where record.hasPrefix("SR Legacy "): self = .srLegacy
            case "openfoodfacts": self = .openFoodFacts
            default: return nil
            }
        }
    }

    /// How a source states carbohydrate.
    enum Convention: String {
        /// Available carbohydrate in monosaccharide equivalents, which is what the database holds.
        case monosaccharide
        /// Available carbohydrate by weight, with its starch and sugars.
        case byWeight = "by_weight"
        /// Total carbohydrate by difference, fibre included, with its sugars.
        case byDifference = "by_difference"
    }

    var food: String
    var source: Source
    var dataset: String
    var record: String
    var form: String
    /// The record's weight in a food mixed from several.
    var grams: Double?
    var values: [Nutrient: Double] = [:]
    /// Set where the carbohydrate was converted (estimation 5.4).
    var conversion: String?

    init(_ row: SourceTables.Row) throws {
        food = try row.text("food")
        dataset = try row.text("dataset")
        record = try row.text("record")
        form = try row.text("form")
        guard let source = Source(dataset: dataset, record: record) else {
            throw Refusal("\(row.table): \(food): \(dataset) \(record) is of no source composition comes from")
        }
        self.source = source
        grams = try row.number("grams")
        for nutrient in Nutrient.allCases { values[nutrient] = try row.number(nutrient.rawValue) }
        if values[.carbohydrate] != nil { try convertCarbohydrate(row) }
    }

    private mutating func convertCarbohydrate(_ row: SourceTables.Row) throws {
        guard let convention = row.cells["convention"].flatMap(Convention.init) else {
            throw Refusal("\(row.table): \(food), \(record): no convention for its carbohydrate")
        }
        func part(_ column: String) throws -> Double {
            guard let value = try row.number(column) else {
                throw Refusal("\(row.table): \(food), \(record): \(convention.rawValue) needs \(column)")
            }
            return value
        }
        let rule = "starch × 1.10 + disaccharides × 1.05 + monosaccharides"
        let starch: Double
        switch convention {
        case .monosaccharide:
            return
        case .byWeight:
            starch = try part("starch_g")
            conversion = rule
        case .byDifference:
            // What is left after the fibre and the sugars is the starch.
            starch = try part("carbohydrate_g") - part("fibre_g") - part("disaccharides_g") - part("monosaccharides_g")
            conversion = "less fibre; \(rule)"
        }
        values[.carbohydrate] = try starch * 1.10 + part("disaccharides_g") * 1.05 + part("monosaccharides_g")
    }

    /// The foods of the list that are eaten raw. Another food's record of it raw, or of any food dried, is not of it as served.
    private static let eatenRaw: Set = [
        "salad_leaves", "apple", "banana", "tomato", "avocado", "strawberries", "blueberries", "raspberries", "grapes", "orange", "pear", "kiwi",
        "melon", "mango", "pineapple", "peach", "plum", "cherries", "lemon", "cucumber", "pepper", "onion",
    ]

    var isServedForm: Bool {
        form != "dried" && (form != "raw" || Self.eatenRaw.contains(food))
    }
}

/// A food's density in g/cm³ as served: stated, or a measure's grams divided by its millilitres (estimation 5.5).
struct DensityRow {
    var food: String
    var dataset: String
    /// Nothing where the source names no record of its own.
    var record: String?
    var density: Double

    init(_ row: SourceTables.Row) throws {
        food = try row.text("food")
        dataset = try row.text("dataset")
        record = row.cells["record"]
        if let stated = try row.number("density") {
            density = stated
        } else if let grams = try row.number("grams"), let millilitres = try row.number("millilitres") {
            density = grams / millilitres
        } else {
            throw Refusal("\(row.table): \(food) has neither a density nor a measure")
        }
    }
}

/// A food's household serving (estimation 5.6).
struct ServingRow {
    var food: String
    var dataset: String
    var record: String?
    var serving: Serving

    init(_ row: SourceTables.Row) throws {
        food = try row.text("food")
        dataset = try row.text("dataset")
        record = row.cells["record"]
        guard let grams = try row.number("grams_per_unit"), let step = try row.number("step") else {
            throw Refusal("\(row.table): \(food) has no grams_per_unit or no step")
        }
        serving = try Serving(unit: row.text("unit"), plural: row.text("plural"), gramsPerUnit: grams, step: step)
    }
}
