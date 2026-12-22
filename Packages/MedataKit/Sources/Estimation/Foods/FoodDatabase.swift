import Foundation
import Platform

/// The bundled food database (5.3 to 5.6), decoded once at launch. Training's food-database command
/// writes it through this type, with snake-case and sorted keys. The app converts no value: a
/// carbohydrate stated by another convention was converted when the file was built, and its
/// `conversion` says how (5.4).
public struct FoodDatabase: Sendable, Codable, Equatable {
    public var edition: String
    public var foodListVersion: String
    /// Each source table's dataset and version.
    public var sources: [SourceTable]
    /// The calibration's lineage; absent where none was built in.
    public var calibration: CalibrationLineage?
    /// Read by About (platform 8.4).
    public var licence: [LicenceRecord]
    /// In food-list order.
    public var foods: [Food]

    private enum CodingKeys: String, CodingKey {
        case edition, foodListVersion = "food_list_version", sources, calibration, licence, foods
    }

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

    /// Decodes a file and refuses it when its food list is not `FoodList`: another version, or foods
    /// that are not the list's keys and kinds in its order.
    public static func load(_ data: Data) throws -> FoodDatabase {
        let database = try JSONDecoder().decode(FoodDatabase.self, from: data)
        let sameFoods = database.foods.map(\.id) == FoodList.keys
            && database.foods.indices.allSatisfy { database.foods[$0].kind == FoodList.kind(of: $0) }
        guard database.foodListVersion == FoodList.version, sameFoods else {
            throw FoodDatabaseError.foodListDiffers
        }
        return database
    }

    /// The food with a food-list key.
    public func food(_ key: String) -> Food? {
        foods.first { $0.id == key }
    }

    /// The food of a class index; nil for the three special classes.
    public func food(classIndex: Int) -> Food? {
        foods.indices.contains(classIndex) ? foods[classIndex] : nil
    }
}

public enum FoodDatabaseError: Error, Equatable {
    case foodListDiffers
}

public enum FoodKind: String, Sendable, Codable {
    case solid, liquid
}

/// One food of the list as served.
public struct Food: Sendable, Codable, Equatable, Identifiable {
    /// The food-list key, as `white_rice`.
    public var id: String
    /// As shown.
    public var name: String
    public var kind: FoodKind
    /// g/cm³ as served, including the air between its pieces (5.5).
    public var density: Sourced<Double>
    /// Per 100 g; energy in kJ (5.3).
    public var energy: Sourced<Double>
    public var carbohydrate: Sourced<Double>
    public var protein: Sourced<Double>
    public var fat: Sourced<Double>
    public var fibre: Sourced<Double>
    /// A household serving in use in Ireland and the UK, where the food has one (5.6).
    public var serving: Serving?
    /// By method name (4.8).
    public var calibration: [String: CalibrationFactor]

    public init(
        id: String, name: String, kind: FoodKind, density: Sourced<Double>, energy: Sourced<Double>,
        carbohydrate: Sourced<Double>, protein: Sourced<Double>, fat: Sourced<Double>, fibre: Sourced<Double>,
        serving: Serving?, calibration: [String: CalibrationFactor]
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
        self.serving = serving
        self.calibration = calibration
    }
}

/// A value with the table and entry it came from, and how it was converted where it was (5.4).
public struct Sourced<Value: Sendable & Codable>: Sendable, Codable {
    public var value: Value
    public var source: String
    public var conversion: String?

    public init(value: Value, source: String, conversion: String?) {
        self.value = value
        self.source = source
        self.conversion = conversion
    }
}

extension Sourced: Equatable where Value: Equatable {}

/// A household serving: its unit name and plural, grams per unit, and the step in units (5.6).
public struct Serving: Sendable, Codable, Equatable {
    public var unit: String
    public var plural: String
    public var grams: Double
    public var step: Double

    public init(unit: String, plural: String, grams: Double, step: Double) {
        self.unit = unit
        self.plural = plural
        self.grams = grams
        self.step = step
    }
}

/// The factor a food's measured volume by one method is multiplied by (4.8; training 7.1, 7.7).
public struct CalibrationFactor: Sendable, Codable, Equatable {
    public var factor: Double
    public var status: CalibrationStatus
    public var deviceVerified: Bool

    private enum CodingKeys: String, CodingKey {
        case factor, status, deviceVerified = "device_verified"
    }

    public init(factor: Double, status: CalibrationStatus, deviceVerified: Bool) {
        self.factor = factor
        self.status = status
        self.deviceVerified = deviceVerified
    }
}

public enum CalibrationStatus: String, Sendable, Codable {
    case calibrated, uncalibrated
}

/// What the calibration built into the database was fitted from (training, the calibration file's
/// `lineage`).
public struct CalibrationLineage: Sendable, Codable, Equatable {
    public var codeCommit: String
    public var datasets: [String]
    public var samplesSha256: String
    public var splitSeed: Int
    public var estimatorCommit: String

    private enum CodingKeys: String, CodingKey {
        case codeCommit = "code_commit", datasets, samplesSha256 = "samples_sha256", splitSeed = "split_seed"
        case estimatorCommit = "estimator_commit"
    }

    public init(codeCommit: String, datasets: [String], samplesSha256: String, splitSeed: Int, estimatorCommit: String) {
        self.codeCommit = codeCommit
        self.datasets = datasets
        self.samplesSha256 = samplesSha256
        self.splitSeed = splitSeed
        self.estimatorCommit = estimatorCommit
    }
}

/// A source table's dataset identifier and version (training 7.9).
public struct SourceTable: Sendable, Codable, Equatable {
    public var dataset: String
    public var version: String

    public init(dataset: String, version: String) {
        self.dataset = dataset
        self.version = version
    }
}
