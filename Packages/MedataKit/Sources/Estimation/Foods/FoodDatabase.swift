import Foundation
import Platform

/// The bundled food database in its runtime form (5.3 to 5.6): one file, `FoodDatabase.json`,
/// decoded once at launch. Training's food-database command writes it (training 7.9); the app
/// converts no value.
public struct FoodDatabase: Sendable, Codable, Equatable {
    public var edition: String
    public var foodListVersion: String
    /// Each source table's dataset and version.
    public var sources: [SourceTable]
    /// Absent where no calibration was built in.
    public var calibration: CalibrationLineage?
    /// Read by About (platform 8.4).
    public var licence: [LicenceRecord]
    /// The food list's foods in its order, then the further foods by name.
    public var foods: [Food]

    public init(
        edition: String, foodListVersion: String, sources: [SourceTable], calibration: CalibrationLineage?,
        licence: [LicenceRecord], foods: [Food]
    ) {
        self.edition = edition
        self.foodListVersion = foodListVersion
        self.sources = sources
        self.calibration = calibration
        self.licence = licence
        self.foods = foods
    }

    enum CodingKeys: String, CodingKey {
        case edition, sources, calibration, licence, foods
        case foodListVersion = "food_list_version"
    }

    /// Decodes a file and checks it is for this build's food list: the same version, and the
    /// list's foods first, in its order.
    public static func load(_ data: Data) throws -> FoodDatabase {
        let database = try decode(data)
        guard database.foodListVersion == FoodList.version else {
            throw FoodDatabaseError.foodListVersion(file: database.foodListVersion, estimator: FoodList.version)
        }
        guard database.foods.prefix(FoodList.foods.count).map(\.id) == FoodList.foods.map(\.key),
              zip(database.foods, FoodList.foods).allSatisfy({ $0.kind == $1.kind })
        else { throw FoodDatabaseError.foodsDiffer }
        return database
    }

    /// Decodes a file without checking its food list.
    public static func decode(_ data: Data) throws -> FoodDatabase {
        try JSONDecoder().decode(FoodDatabase.self, from: data)
    }

    /// The file's form: sorted keys, so the same value always gives the same bytes.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// The food for a class of the segmenter; nothing for a class that is not a list food, whose
    /// number is where the further foods begin.
    public func food(at index: Int) -> Food? {
        FoodList.isListFood(index) ? foods[index] : nil
    }

    public func food(_ id: String) -> Food? {
        foods.first { $0.id == id }
    }
}

public enum FoodDatabaseError: Error, Equatable {
    case foodListVersion(file: String, estimator: String)
    case foodsDiffer
}

public enum FoodKind: String, Sendable, Codable {
    case solid, liquid
}

public struct Food: Sendable, Codable, Equatable, Identifiable {
    /// The food-list key, such as `white_rice`, or a further food's record, such as `cofid_11_973`.
    public var id: String
    /// As shown.
    public var name: String
    public var kind: FoodKind
    /// g/cm³ as served, including the air between pieces (5.5).
    public var density: Sourced<Double>
    /// kJ per 100 g.
    public var energy: Sourced<Double>
    /// Available carbohydrate in monosaccharide equivalents, g per 100 g (5.4).
    public var carbohydrate: Sourced<Double>
    public var protein: Sourced<Double>
    public var fat: Sourced<Double>
    /// Absent where the source has none.
    public var fibre: Sourced<Double>?
    /// g per 100 g; absent for a food with none (lookup 2.8).
    public var alcohol: Sourced<Double>?
    /// A household serving, for a food that has one (5.6).
    public var serving: Serving?
    /// The weight usually eaten at once, in grams, with the table and record that give it (lookup 2.1).
    public var usual: Sourced<Double>?
    /// By method name.
    public var calibration: [String: CalibrationFactor]

    public init(
        id: String, name: String, kind: FoodKind, density: Sourced<Double>, energy: Sourced<Double>,
        carbohydrate: Sourced<Double>, protein: Sourced<Double>, fat: Sourced<Double>, fibre: Sourced<Double>?,
        alcohol: Sourced<Double>? = nil, serving: Serving?, usual: Sourced<Double>?, calibration: [String: CalibrationFactor]
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.density = density
        self.energy = energy
        self.carbohydrate = carbohydrate
        self.protein = protein
        self.fat = fat
        self.fibre = fibre
        self.alcohol = alcohol
        self.serving = serving
        self.usual = usual
        self.calibration = calibration
    }
}

/// A value with where it came from: `source` names the table and its entry, and `conversion` is
/// set where the value was converted to available carbohydrate in monosaccharide equivalents (5.4).
public struct Sourced<Value: Sendable & Codable & Equatable>: Sendable, Codable, Equatable {
    public var value: Value
    public var source: String
    public var conversion: String?
    /// True on the carbohydrate of a drink with alcohol whose table gives it as a trace, and absent otherwise. The value
    /// is then 0, and the food lookup does not answer from it (lookup 2.9).
    public var trace: Bool?

    public init(value: Value, source: String, conversion: String? = nil, trace: Bool? = nil) {
        self.value = value
        self.source = source
        self.conversion = conversion
        self.trace = trace
    }
}

/// A household serving: its unit, grams per unit, and the step of the stepper in units (5.6).
public struct Serving: Sendable, Codable, Equatable {
    public var unit: String
    public var plural: String
    public var gramsPerUnit: Double
    public var step: Double
    /// The table and its record, as `Sourced.source` is written.
    public var source: String

    public init(unit: String, plural: String, gramsPerUnit: Double, step: Double, source: String) {
        self.unit = unit
        self.plural = plural
        self.gramsPerUnit = gramsPerUnit
        self.step = step
        self.source = source
    }

    enum CodingKeys: String, CodingKey {
        case unit, plural, step, source
        case gramsPerUnit = "grams_per_unit"
    }
}

/// What a method's measured volume of a food is multiplied by (4.8).
public struct CalibrationFactor: Sendable, Codable, Equatable {
    public var factor: Double
    public var status: CalibrationStatus
    public var deviceVerified: Bool

    public init(factor: Double, status: CalibrationStatus, deviceVerified: Bool) {
        self.factor = factor
        self.status = status
        self.deviceVerified = deviceVerified
    }

    enum CodingKeys: String, CodingKey {
        case factor, status
        case deviceVerified = "device_verified"
    }
}

public enum CalibrationStatus: String, Sendable, Codable {
    case calibrated, uncalibrated
}

/// Where the calibration built into a database came from: the `lineage` of training's calibration file.
public struct CalibrationLineage: Sendable, Codable, Equatable {
    public var codeCommit: String
    public var datasets: [String]
    public var samplesSHA256: String
    public var splitSeed: Int
    public var estimatorCommit: String

    public init(codeCommit: String, datasets: [String], samplesSHA256: String, splitSeed: Int, estimatorCommit: String) {
        self.codeCommit = codeCommit
        self.datasets = datasets
        self.samplesSHA256 = samplesSHA256
        self.splitSeed = splitSeed
        self.estimatorCommit = estimatorCommit
    }

    enum CodingKeys: String, CodingKey {
        case datasets
        case codeCommit = "code_commit"
        case samplesSHA256 = "samples_sha256"
        case splitSeed = "split_seed"
        case estimatorCommit = "estimator_commit"
    }
}

/// One source table a database was built from.
public struct SourceTable: Sendable, Codable, Equatable {
    public var dataset: String
    public var version: String

    public init(dataset: String, version: String) {
        self.dataset = dataset
        self.version = version
    }
}
