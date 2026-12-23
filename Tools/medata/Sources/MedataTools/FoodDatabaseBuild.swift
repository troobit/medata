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

        @Option(help: "The folder of composition.csv, densities.csv and servings.csv.")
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
        let foods = try FoodList.foods.map { entry in
            var food = try Self.food(entry, from: tables, named: named)
            let factors = calibration?.factors.filter { $0.food == entry.key } ?? []
            // 7.8: a factor fitted with another density would scale the wrong mass.
            let isFitted = factors.allSatisfy { $0.density == food.density.value }
            if !isFitted { refitted.append(entry.key) }
            for factor in factors {
                food.calibration[factor.key] = isFitted ? factor.value : CalibrationFactor(factor: 1, status: .uncalibrated, deviceVerified: false)
            }
            return food
        }
        database = FoodDatabase(
            edition: "", foodListVersion: FoodList.version,
            sources: descriptions.map { SourceTable(dataset: $0.id, version: $0.version) }, calibration: calibration?.lineage,
            licence: [try datasets.licenceRecord(descriptions, with: calibration?.licence)], foods: foods
        )
        // 7.9: the edition is that of the file with none.
        database.edition = try String(Self.encoded(database).sha256.prefix(12))
        file = try Self.encoded(database)
        report = try Self.report(foods: foods, tables: tables, cited: cited, descriptions: descriptions, datasets: datasets, refitted: refitted)
    }

    private static func encoded(_ database: FoodDatabase) throws -> Data {
        try database.encoded() + Data("\n".utf8)
    }

    /// Every record the tables name, by its dataset.
    private static func cited(by tables: SourceTables) -> [String: Set<String>] {
        var cited: [String: Set<String>] = [:]
        let named = tables.composition.map { ($0.dataset, Optional($0.record)) } + tables.densities.map { ($0.dataset, $0.record) }
            + tables.servings.map { ($0.dataset, $0.record) }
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
            serving: tables.servings.first { $0.food == entry.key }?.serving, calibration: [:]
        )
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
    /// own names, as `USDA SR Legacy, 11584`.
    private static func source(_ record: String?, of table: Datasets.Description) -> String {
        guard let record else { return "\(table.name) \(table.version)" }
        if table.id == "usda_fdc", let space = record.lastIndex(of: " ") { return "USDA \(record[..<space]), \(record[space...].dropFirst())" }
        return "\(table.name) \(table.version), \(record)"
    }

    // MARK: What is printed

    private static func report(
        foods: [Food], tables: SourceTables, cited: [String: Set<String>], descriptions: [Datasets.Description], datasets: Datasets, refitted: [String]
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
            + tables.servings.filter { $0.record == nil }.map { "serving of \($0.food)" }
        let checks = [
            ("datasets absent", absent), ("datasets whose records were not looked up", unread), ("records the dataset does not hold", missing),
            ("values whose row names no record", recordless), ("not a served form", unserved),
            ("factors set to 1, fitted with another density", refitted),
        ]
        return Report(tables: [
            Table(
                title: "foods", columns: ["food", "density_g_cm3", "carbohydrate_g", "energy_kj", "source"],
                rows: foods.map {
                    [.text($0.id), .number($0.density.value), .number($0.carbohydrate.value), .number($0.energy.value), .text($0.carbohydrate.source)]
                }
            ),
            Table(
                title: "checks", columns: ["check", "count", "found"],
                rows: checks.map { [.text($0.0), .integer($0.1.count), .text($0.1.joined(separator: ", "))] }
            ),
        ])
    }
}

/// What the food database takes from a calibration file (training design, Calibration file).
private struct CalibrationFile: Decodable {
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
