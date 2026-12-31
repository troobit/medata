import ArgumentParser
import Estimation
import Foundation
import Platform

/// `medata food-db`: the food database's commands.
struct FoodDatabaseCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "food-db", abstract: "The bundled food database.", subcommands: [Build.self]
    )

    /// `medata food-db build`: writes the bundled food database from its source tables (7.9).
    struct Build: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Builds the food database from its source tables.")

        @Option(help: "The folder of composition.csv, densities.csv, servings.csv and groups.csv.")
        var sources: URL

        @Option(help: "The calibration file whose factors the database takes.")
        var calibration: URL?

        @OptionGroup var shared: SharedOptions

        func run() throws {
            let build = try FoodDatabaseBuild(sources: sources, calibration: calibration, datasets: Datasets())
            print(build.report.text)
            try shared.write(build.file)
        }
    }
}

/// One build of the food database: the value, the file and what is printed.
struct FoodDatabaseBuild {
    var database: FoodDatabase
    var file: Data
    var report: Report

    init(sources: URL, calibration calibrationFile: URL?, datasets: Datasets) throws {
        let tables = try SourceTables(folder: sources)
        let calibration = try calibrationFile.map(CalibrationFile.read)

        let cited = Self.cited(by: tables)
        let descriptions = try cited.keys.sorted().map(datasets.describe)
        let named = Dictionary(uniqueKeysWithValues: descriptions.map { ($0.id, $0) })

        var refitted: [String] = []
        var listed = try FoodList.foods.map { entry in
            var food = try Self.food(entry, from: tables, named: named)
            if let calibration, !calibration.calibrate(&food) { refitted.append(entry.key) }
            return food
        }
        // The workbook is read only where there are groups to pick from it.
        let records = tables.groups.isEmpty ? [] : try datasets.cofidRecords()
        let cofid = try datasets.describe("cofid")
        listed = listed.map { Self.holdingAlcohol($0, of: records, in: cofid) }
        let further = try Self.further(than: listed, from: tables, named: named, records: records, in: cofid)
        let foods = try Self.served(listed + FoodIndex(further.foods).foods(), from: tables, named: named, datasets: datasets)
        database = FoodDatabase(
            edition: "", foodListVersion: FoodList.version,
            sources: descriptions.map { SourceTable(dataset: $0.id, version: $0.version) }, calibration: calibration?.lineage,
            licence: [try datasets.licenceRecord(descriptions, with: calibration?.licence)],
            foods: foods
        )
        database.edition = try database.ownEdition()
        file = try database.file()
        report = try Self.report(
            listed: listed, further: further, tables: tables, cited: cited, descriptions: descriptions, datasets: datasets, refitted: refitted
        )
    }


    /// Every record the tables name, by its dataset.
    private static func cited(by tables: SourceTables) -> [String: Set<String>] {
        var cited: [String: Set<String>] = [:]
        let named = tables.composition.map { ($0.dataset, Optional($0.record)) } + tables.densities.map { ($0.dataset, $0.record) }
            + tables.servings.flatMap(\.weights).map { ($0.dataset, $0.entry) } + tables.groups.compactMap { row in row.dataset.map { ($0, row.record) } }
        for (dataset, record) in named { cited[dataset, default: []].formUnion(record.map { [$0] } ?? []) }
        return cited
    }

    // MARK: One food

    private static func food(_ entry: FoodList.Entry, from tables: SourceTables, named: [String: Datasets.Description]) throws -> Food {
        let composition = compositions(of: entry.key, from: tables, named: named)
        /// The first source in the order that has the value.
        func value(_ nutrient: Nutrient) throws -> Sourced<Double> {
            guard let found = composition.first(where: { $0.values[nutrient] != nil }), let value = found.values[nutrient] else {
                throw Refusal("composition.csv: \(entry.key) has no \(nutrient.rawValue)")
            }
            return Sourced(value: value, source: found.source, conversion: nutrient == .carbohydrate ? found.conversion : nil)
        }
        guard let density = tables.densities.first(where: { $0.food == entry.key }), let table = named[density.dataset] else {
            throw Refusal("densities.csv: no \(entry.key)")
        }
        let words = entry.key.replacing("_", with: " ")
        return try Food(
            id: entry.key, name: words.prefix(1).uppercased() + words.dropFirst(), kind: entry.kind,
            density: Sourced(value: density.density, source: source(density.record, of: table)), energy: value(.energy),
            carbohydrate: value(.carbohydrate), protein: value(.protein), fat: value(.fat), fibre: value(.fibre),
            serving: nil, usual: nil, calibration: [:]
        )
    }

    /// The food with the alcohol of the CoFID record its carbohydrate is from, and that carbohydrate marked where the
    /// record gives it as a trace. A mixture's source is no one record, so it holds neither (lookup 2.8, 2.9).
    private static func holdingAlcohol(_ food: Food, of records: [CoFIDRecord], in cofid: Datasets.Description) -> Food {
        guard let record = records.first(where: { source($0.code, of: cofid) == food.carbohydrate.source }) else { return food }
        var food = food
        food.alcohol = record.alcohol.map { Sourced(value: $0, source: food.carbohydrate.source) }
        food.carbohydrate.trace = record.isCarbohydrateTrace ? true : nil
        return food
    }

    private struct Composition {
        var source: String
        var values: [Nutrient: Double]
        var conversion: String?
    }

    /// What each source that has the food says of it, in the sources' order.
    private static func compositions(of food: String, from tables: SourceTables, named: [String: Datasets.Description]) -> [Composition] {
        CompositionRow.Source.allCases.flatMap { source in
            let rows = tables.composition.filter { $0.food == food && $0.source == source }
            guard let first = rows.first, let table = named[first.dataset] else { return [Composition]() }
            guard rows.allSatisfy({ $0.grams != nil }) else {
                return rows.map { Composition(source: Self.source($0.record, of: table), values: $0.values, conversion: $0.conversion) }
            }
            return [mixture(of: rows, from: table)]
        }
    }

    /// Records mixed by weight, to one decimal place: a food no source holds as it is served (estimation 5.4).
    private static func mixture(of rows: [CompositionRow], from table: Datasets.Description) -> Composition {
        let total = rows.reduce(0) { $0 + ($1.grams ?? 0) }
        var values: [Nutrient: Double] = [:]
        for nutrient in Nutrient.allCases {
            let parts = rows.compactMap { row in row.values[nutrient].map { $0 * (row.grams ?? 0) } }
            if parts.count == rows.count { values[nutrient] = (parts.reduce(0, +) / total * 10).rounded() / 10 }
        }
        let records = rows.map { "\(String(format: "%g", $0.grams ?? 0)) g of \($0.record)" }.joined(separator: " with ")
        return Composition(source: source(records, of: table), values: values, conversion: rows.compactMap(\.conversion).first)
    }

    /// A table and its record, as `CoFID 2021, 11-720`. FoodData Central's two tables go by their
    /// own names, as `USDA SR Legacy, 11584`, and a portion follows its record.
    private static func source(_ record: String?, of table: Datasets.Description) -> String {
        guard let record else { return "\(table.name) \(table.version)" }
        if table.id == "usda_fdc", let parts = record.wholeMatch(of: /(.+?) (\d+(?:, .+)?)/) { return "USDA \(parts.1), \(parts.2)" }
        return "\(table.name) \(table.version), \(record)"
    }

    // MARK: Further foods

    /// CoFID's foods that are not in the food list, and what became of each group's records.
    private struct Further {
        var foods: [Food] = []
        var groups: [String: (kept: Int, leftOut: Int)] = [:]
    }

    /// Each record that `groups.csv` keeps and that has every value but fibre (estimation 5.3).
    private static func further(
        than listed: [Food], from tables: SourceTables, named: [String: Datasets.Description], records: [CoFIDRecord], in cofid: Datasets.Description
    ) throws -> Further {
        let densities = tables.groups.map { density(of: $0, among: listed, named: named) }
        // The records that are a food of the list, and not those one is mixed from.
        var used = Set(tables.composition.filter { $0.dataset == cofid.id && $0.grams == nil }.map(\.record))
        var further = Further()
        for record in records {
            // CoFID gives 13-669 to two foods. The first is the list's, and the second is a further food.
            if used.remove(record.code) != nil {
                further.groups[record.group, default: (0, 0)].leftOut += 1
                continue
            }
            guard let row = tables.groups.firstIndex(where: { $0.fits(record) }) else {
                throw Refusal("groups.csv: no row for \(record.group), \(record.name)")
            }
            func value(_ nutrient: Nutrient) -> Sourced<Double>? {
                record.values[nutrient].map { Sourced(value: $0, source: source(record.code, of: cofid)) }
            }
            if let kind = tables.groups[row].kind, let density = densities[row], let energy = value(.energy),
               let carbohydrate = value(.carbohydrate), let protein = value(.protein), let fat = value(.fat) {
                further.foods.append(holdingAlcohol(Food(
                    id: "cofid_" + record.code.replacing("-", with: "_"), name: record.name, kind: kind, density: density, energy: energy,
                    carbohydrate: carbohydrate, protein: protein, fat: fat, fibre: value(.fibre), serving: nil, usual: nil,
                    calibration: [:]
                ), of: [record], in: cofid))
                further.groups[record.group, default: (0, 0)].kept += 1
            } else {
                further.groups[record.group, default: (0, 0)].leftOut += 1
            }
        }
        let foods = listed + further.foods
        for texts in [foods.map(\.id), foods.map { $0.name.lowercased() }] {
            let repeated = Dictionary(grouping: texts, by: \.self).filter { $1.count > 1 }.keys.sorted()
            guard repeated.isEmpty else { throw Refusal("groups.csv: more than one food is \(repeated.joined(separator: ", "))") }
        }
        return further
    }

    /// A row's own density, or the middle one of the foods most like it, whose source says so (estimation 5.5).
    private static func density(of row: GroupRow, among listed: [Food], named: [String: Datasets.Description]) -> Sourced<Double>? {
        if let density = row.density, let table = row.dataset.flatMap({ named[$0] }) {
            return Sourced(value: density, source: source(row.record, of: table))
        }
        let foods = listed.filter { row.like.contains($0.id) }
        guard !foods.isEmpty else { return nil }
        let values = foods.map(\.density.value).sorted()
        return Sourced(
            value: (values[(values.count - 1) / 2] + values[values.count / 2]) / 2,
            source: (foods.count == 1 ? "density of " : "middle density of ") + foods.map(\.name).joined(separator: ", ")
        )
    }

    // MARK: Servings

    /// The foods with the servings that `servings.csv` gives them (estimation 5.6, lookup 2.1).
    private static func served(
        _ foods: [Food], from tables: SourceTables, named: [String: Datasets.Description], datasets: Datasets
    ) throws -> [Food] {
        let unknown = Set(tables.servings.map(\.food)).subtracting(foods.map(\.id)).sorted()
        guard unknown.isEmpty else { throw Refusal("servings.csv: the database has no \(unknown.joined(separator: ", "))") }
        let rows = Dictionary(grouping: tables.servings, by: \.food)
        let repeated = rows.filter { $1.count > 1 }.keys.sorted()
        guard repeated.isEmpty else { throw Refusal("servings.csv: more than one row for \(repeated.joined(separator: ", "))") }
        let isPortionCited = tables.servings.flatMap(\.weights).contains { $0.grams == nil }
        let portions = isPortionCited ? try datasets.portions() : [:]
        func sourced(_ weight: ServingRow.Weight) throws -> Sourced<Double> {
            guard let table = named[weight.dataset], let grams = weight.grams ?? portions[weight.record] else {
                throw Refusal("servings.csv: \(weight.dataset) has no \(weight.record)")
            }
            return Sourced(value: grams, source: source(weight.record, of: table))
        }
        return try foods.map { food in
            guard let row = rows[food.id]?.first else { return food }
            var food = food
            food.serving = try row.unit.map {
                let weight = try sourced($0.weight)
                return Serving(unit: $0.unit, plural: $0.plural, gramsPerUnit: weight.value, step: $0.step, source: weight.source)
            }
            food.usual = try row.usual.map(sourced)
            return food
        }
    }

    // MARK: What is printed

    private static func report(
        listed: [Food], further: Further, tables: SourceTables, cited: [String: Set<String>], descriptions: [Datasets.Description],
        datasets: Datasets, refitted: [String]
    ) throws -> Report {
        var (absent, unread, missing): ([String], [String], [String]) = ([], [], [])
        for dataset in descriptions {
            switch try datasets.look(up: cited[dataset.id, default: []].sorted(), in: dataset) {
            case .absent: absent.append(dataset.id)
            case .unread: unread.append(dataset.id)
            case .missing(let records): missing += records.map { "\(dataset.id) \($0)" }
            }
        }
        // Rows mixed by weight are of a food's parts, and the mixture is the food as served.
        let unserved = FoodList.foods.compactMap { entry in
            tables.composition.first { $0.food == entry.key && $0.grams == nil && !$0.isServedForm }.map { "\(entry.key) (\($0.form))" }
        }
        let recordless = tables.densities.filter { $0.record == nil }.map { "density of \($0.food)" }
        let checks = [
            ("datasets absent", absent), ("datasets whose records were not looked up", unread), ("records the dataset does not hold", missing),
            ("values whose row names no record", recordless), ("not a served form", unserved),
            ("factors set to 1, fitted with another density", refitted),
            (
                "carbohydrate a trace, in a drink with alcohol",
                (listed + further.foods).filter { $0.carbohydrate.trace == true }.map(\.id)
            ),
        ]
        let groups = further.groups.sorted { $0.key < $1.key }
        return Report(tables: [
            Table(
                title: "foods", columns: ["food", "density_g_cm3", "carbohydrate_g", "energy_kj", "source"],
                rows: listed.map {
                    [.text($0.id), .number($0.density.value), .number($0.carbohydrate.value), .number($0.energy.value), .text($0.carbohydrate.source)]
                }
            ),
            Table(
                title: "further foods", columns: ["cofid_group", "foods", "left_out"],
                rows: groups.map { [.text($0.key), .integer($0.value.kept), .integer($0.value.leftOut)] }
                    + [[.text("all"), .integer(further.foods.count), .integer(groups.reduce(0) { $0 + $1.value.leftOut })]]
            ),
            Table(
                title: "checks", columns: ["check", "count", "found"],
                rows: checks.map { [.text($0.0), .integer($0.1.count), .text($0.1.joined(separator: ", "))] }
            ),
        ])
    }
}

extension FoodDatabase {
    /// The file as it is written.
    fileprivate func file() throws -> Data {
        try encoded() + Data("\n".utf8)
    }

    /// 7.9: the edition is that of the file with none.
    fileprivate func ownEdition() throws -> String {
        var database = self
        database.edition = ""
        return try String(database.file().sha256.prefix(12))
    }

    /// The database with a calibration's factors in place of all of its own, and the edition that goes with them.
    func calibrated(by calibration: CalibrationFile) throws -> FoodDatabase {
        var database = self
        for index in database.foods.indices {
            database.foods[index].calibration = [:]
            _ = calibration.calibrate(&database.foods[index])
        }
        database.calibration = calibration.lineage
        database.edition = try database.ownEdition()
        return database
    }
}

/// What the food database takes from a calibration file (training design, Calibration file).
struct CalibrationFile: Decodable {
    struct Factor: Decodable {
        var food: String
        /// The method.
        var key: String
        var factor: Double
        var status: CalibrationStatus
        var deviceVerified: Bool
        /// The density the factor was fitted with.
        var density: Double

        enum CodingKeys: String, CodingKey {
            case food, key, factor, status, density
            case deviceVerified = "device_verified"
        }

        var value: CalibrationFactor { CalibrationFactor(factor: factor, status: status, deviceVerified: deviceVerified) }
    }

    var lineage: CalibrationLineage
    var licence: LicenceRecord
    var factors: [Factor]

    /// Gives a food its factors. A factor fitted with another density would scale the wrong mass, so
    /// each is then 1, and the answer is false (7.8).
    func calibrate(_ food: inout Food) -> Bool {
        let own = factors.filter { $0.food == food.id }
        let isFitted = own.allSatisfy { $0.density == food.density.value }
        for factor in own {
            food.calibration[factor.key] = isFitted ? factor.value : CalibrationFactor(factor: 1, status: .uncalibrated, deviceVerified: false)
        }
        return isFitted
    }

    /// Refuses a file that lacks a member, its lineage's included (7.11).
    static func read(_ file: URL) throws -> CalibrationFile {
        do {
            let calibration = try JSONDecoder().decode(CalibrationFile.self, from: Data(contentsOf: file))
            try SourceTables.checkFoods(calibration.factors.map(\.food), in: file.lastPathComponent, needsAll: false)
            return calibration
        } catch DecodingError.keyNotFound(let key, let context) {
            throw Refusal("\(file.lastPathComponent): no \((context.codingPath + [key]).map(\.stringValue).joined(separator: "."))")
        }
    }
}
