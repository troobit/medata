import Estimation
import Foundation
import TabularData

/// The food database's source tables, `Tools/food_db/sources/` (training design, Food database sources).
struct SourceTables {
    var composition: [CompositionRow]
    var densities: [DensityRow]
    var servings: [ServingRow]
    /// In the file's order, which decides between two rows that fit a record.
    var groups: [GroupRow]

    init(folder: URL) throws {
        composition = try Self.rows(of: "composition.csv", in: folder).map(CompositionRow.init)
        densities = try Self.rows(of: "densities.csv", in: folder).map(DensityRow.init)
        servings = try Self.rows(of: "servings.csv", in: folder).map(ServingRow.init)
        groups = try Self.rows(of: "groups.csv", in: folder).map(GroupRow.init)
        try Self.checkFoods(composition.map(\.food), in: "composition.csv", needsAll: true)
        try Self.checkFoods(densities.map(\.food), in: "densities.csv", needsAll: true)
        try Self.checkFoods(groups.flatMap(\.like), in: "groups.csv", needsAll: false)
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

        /// g/cm³: stated, or a measure's grams divided by its millilitres (estimation 5.5).
        func density() throws -> Double? {
            if let stated = try number("density") { return stated }
            guard let grams = try number("grams"), let millilitres = try number("millilitres") else { return nil }
            return grams / millilitres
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

/// A food's density in g/cm³ as served (estimation 5.5).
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
        guard let density = try row.density() else { throw Refusal("\(row.table): \(food) has neither a density nor a measure") }
        self.density = density
    }
}

/// What the records of a CoFID group become (estimation 5.3, 5.5). The first row that fits a record
/// decides, so rows that pick records by their words stand above the row of the rest of the group.
struct GroupRow {
    /// A group with those beneath it: `J`, fish, holds `JA`, white fish. Empty for every group.
    var group: String
    /// The record's name holds one of these phrases. None is every record of the group.
    var phrases: [String]
    /// Nothing where the records are left out.
    var kind: FoodKind?
    /// The list's foods most like the records, which take the middle one of their densities.
    var like: [String]
    /// A density of the records' own with its source, where no food of the list is like them.
    var density: Double?
    var dataset: String?
    var record: String?

    init(_ row: SourceTables.Row) throws {
        group = row.cells["group"] ?? ""
        phrases = (row.cells["words"] ?? "").split(separator: ";").map(Self.words)
        kind = try FoodKind(rawValue: row.text("kind"))
        like = (row.cells["like"] ?? "").split(separator: " ").map(String.init)
        density = try row.density()
        dataset = row.cells["dataset"]
        record = row.cells["record"]
        let isLeftOut = try row.text("kind") == "left out"
        guard isLeftOut || (kind != nil && like.isEmpty == (density != nil && dataset != nil)) else {
            throw Refusal("\(row.table): \(group) \(row.cells["words"] ?? ""): neither left out nor a kind with one density")
        }
    }

    func fits(_ record: CoFIDRecord) -> Bool {
        record.group.hasPrefix(group) && (phrases.isEmpty || phrases.contains(where: record.words.contains))
    }

    /// A text's words in lower case with a space on each side, so that a phrase is found as whole words.
    static func words(_ text: some StringProtocol) -> String {
        " " + text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
    }
}

/// A food of CoFID's sheet of proximates.
struct CoFIDRecord {
    var code: String
    var name: String
    /// The group's code, such as `AF`.
    var group: String
    /// Per 100 g. `Tr` in the sheet is 0; `N` and an empty cell are no value.
    var values: [Nutrient: Double]
    /// g per 100 g, where it is above 0.
    var alcohol: Double?
    /// Whether the sheet gives the carbohydrate of a food with alcohol as `Tr`. Makers give such a lager about 2.5 g
    /// per 100 ml, so the food lookup does not take it for 0 (lookup 2.9).
    var isCarbohydrateTrace: Bool
    /// The name as `GroupRow` compares it.
    var words: String

    /// Nothing for a row above the foods. `cells` are by their columns' letters.
    init?(_ cells: [String: String]) {
        guard let code = cells["A"], code.wholeMatch(of: /\d+-\d+/) != nil, let name = cells["B"], let group = cells["D"] else { return nil }
        self.code = code
        self.name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        self.group = group
        words = GroupRow.words(name)
        let columns: [Nutrient: String] = [.protein: "J", .fat: "K", .carbohydrate: "L", .energy: "N", .fibre: "Z"]
        // A few cells hold a number as binary arithmetic left it, such as 1.7999999999999998.
        func value(_ column: String) -> Double? {
            cells[column].flatMap { $0 == "Tr" ? 0 : Double($0) }.map { ($0 * 100).rounded() / 100 }
        }
        values = columns.compactMapValues(value)
        alcohol = value("X").flatMap { $0 > 0 ? $0 : nil }
        isCarbohydrateTrace = alcohol != nil && cells["L"] == "Tr"
    }
}

/// A food's household serving (estimation 5.6), its usual serving (lookup 2.1), or both.
struct ServingRow {
    /// A weight and where it is published.
    struct Weight {
        var dataset: String
        var record: String
        /// Nothing for a record of FoodData Central, whose weight is read from its file.
        var grams: Double?

        /// The record without the portion that one of FoodData Central's ends with: `SR Legacy 18293, small`.
        var entry: String { isFoodDataCentral ? String(record.prefix { $0 != "," }) : record }
        fileprivate var isFoodDataCentral: Bool { dataset == "usda_fdc" }

        fileprivate init(_ row: SourceTables.Row, grams: String, dataset: String, record: String) throws {
            self.dataset = try row.text(dataset)
            self.record = try row.text(record)
            self.grams = try row.number(grams)
            guard isFoodDataCentral ? self.grams == nil : (self.grams ?? 0) > 0 else {
                throw Refusal("\(row.table): \(try row.text("food")): \(grams) is \(isFoodDataCentral ? "read from FoodData Central's file" : "not a weight")")
            }
        }
    }

    struct Unit {
        var unit: String
        var plural: String
        var step: Double
        var weight: Weight
    }

    var food: String
    var unit: Unit?
    var usual: Weight?

    var weights: [Weight] { [unit?.weight, usual].compactMap(\.self) }

    init(_ row: SourceTables.Row) throws {
        food = try row.text("food")
        if ["unit", "plural", "grams_per_unit", "step", "dataset", "record"].contains(where: { row.cells[$0] != nil }) {
            guard let step = try row.number("step") else { throw Refusal("\(row.table): \(food) has no step") }
            unit = try Unit(
                unit: row.text("unit"), plural: row.text("plural"), step: step,
                weight: Weight(row, grams: "grams_per_unit", dataset: "dataset", record: "record")
            )
        }
        if ["usual_grams", "usual_dataset", "usual_record"].contains(where: { row.cells[$0] != nil }) {
            usual = try Weight(row, grams: "usual_grams", dataset: "usual_dataset", record: "usual_record")
        }
        guard !weights.isEmpty else { throw Refusal("\(row.table): \(food) has neither a unit nor a usual serving") }
    }
}
