import Foundation
import GRDB
import Records

/// A meal as `MealStore` reads it back: its event, with the meal's time and row summary; the
/// estimate as estimated, without its masks, which are the meal's files (8.3); the corrections in
/// order; the remote request's record; and how the top-down photo is turned to be drawn upright.
public struct RecordedMeal: Sendable, Equatable {
    public var event: Event
    public var estimate: Estimate
    public var corrections: [Correction]
    public var remote: RemoteRecord?
    public var displayOrientation: Orientation

    public init(event: Event, estimate: Estimate, corrections: [Correction], remote: RemoteRecord?, displayOrientation: Orientation) {
        self.event = event
        self.estimate = estimate
        self.corrections = corrections
        self.remote = remote
        self.displayOrientation = displayOrientation
    }
}

public enum MealStoreError: Error, Equatable {
    /// The meal is not stored.
    case notFound
    /// A stored value this build cannot read, by table and column.
    case unreadable(String)
}

/// The rows of a meal in estimation's tables (`EstimationSchema`): written once by `insert`, and read
/// back whole. Identities are bound as `uuidString` and times as whole milliseconds.
enum MealRows {
    // MARK: Writing

    static func insert(_ estimate: Estimate, displayOrientation: Orientation, event: UUID, _ db: Database) throws {
        let id = event.uuidString
        try insert("meal", [
            ("event", id), ("path", estimate.path.rawValue), ("chosen_method", estimate.chosen?.rawValue),
            ("estimate_order", try estimate.order.map(json)), ("carbohydrate", estimate.totals.carbohydrate),
            ("plate_mass", estimate.totals.mass), ("fat", estimate.totals.fat), ("confidence", estimate.confidence?.value),
            ("tier", estimate.tier?.rawValue), ("segmentation_factor", estimate.confidence?.factors.segmentation),
            ("geometry_factor", estimate.confidence?.factors.geometry), ("tilt_deviation_top", estimate.tilt.top),
            ("tilt_deviation_oblique", estimate.tilt.oblique), ("tier_bound", estimate.tierBound),
            ("surface_kind", estimate.surface?.kind.rawValue), ("surface_source", estimate.surface?.source),
            ("surface_residual", estimate.surface?.residual), ("depth_coverage", estimate.depthCoverage),
            ("depth_scale_factor", estimate.depthScaleFactor), ("own_scale", estimate.ownScale),
            ("own_scale_reliability", estimate.ownScaleReliability), ("stereo_points", estimate.stereoPoints),
            ("degraded", estimate.degraded?.rawValue), ("unsupported_liquid", estimate.unsupportedLiquid), ("stub", estimate.stub),
            ("food_list_version", estimate.foodListVersion), ("food_database_edition", estimate.foodDatabaseEdition),
            ("build_stamp", estimate.buildStamp), ("segmenter_input_side", estimate.segmenterInputSide),
            ("photo_width", estimate.photoSize.width), ("photo_height", estimate.photoSize.height),
            ("display_orientation", displayOrientation.rawValue),
        ], db)
        for model in estimate.models {
            try insert("meal_model", [
                ("event", id), ("role", model.role.rawValue), ("source", model.identity.source.rawValue), ("version", model.identity.version),
            ], db)
        }
        for factor in estimate.confidence?.factors.named ?? [] {
            try insert("meal_factor", [("event", id), ("name", factor.name), ("value", factor.value)], db)
        }
        for food in estimate.foods {
            try insert("meal_food", [
                ("event", id), ("number", food.number), ("origin", food.origin.rawValue), ("food", food.food), ("name", food.name),
                ("kind", food.kind.rawValue), ("volume", food.volume), ("mass", food.mass), ("carbohydrate", food.carbohydrate),
                ("protein", food.protein), ("fat", food.fat), ("fibre", food.fibre), ("energy", food.energy),
                ("density", food.composition?.density.value), ("composition", try food.composition.map(json)),
                ("note", food.note?.rawValue),
            ], db)
            for method in food.methods {
                try insert("meal_food_method", [
                    ("event", id), ("number", food.number), ("method", method.method.rawValue), ("volume", method.volume),
                    ("factor", method.factor), ("status", method.calibration?.status.rawValue),
                    ("device_verified", method.calibration?.deviceVerified),
                ], db)
            }
            for (rank, other) in food.others.enumerated() {
                try insert("meal_food_other", [
                    ("event", id), ("number", food.number), ("rank", rank + 1), ("food", FoodList.keys[other.classIndex]),
                    ("thousandths", other.thousandths),
                ], db)
            }
        }
    }

    static func insert(_ correction: Correction, sequence: Int, event: UUID, _ db: Database) throws {
        let author = switch correction.author {
        case .user: "user"
        case .model(let identifier): identifier
        }
        try insert("meal_correction", [
            ("id", correction.id.uuidString), ("event", event.uuidString), ("sequence", sequence), ("at", correction.at.milliseconds),
            ("author", author), ("kind", correction.change.kind), ("row", correction.change.row), ("payload", try json(correction.change)),
        ], db)
    }

    static func insert(_ remote: RemoteRecord, event: UUID, _ db: Database) throws {
        try insert("meal_remote", [
            ("event", event.uuidString), ("provider", remote.provider), ("model_identifier", remote.modelIdentifier), ("tag", remote.tag),
            ("wording_version", remote.wordingVersion), ("sent_at", remote.sentAt.milliseconds), ("duration_ms", remote.duration),
            ("input_tokens", remote.inputTokens), ("output_tokens", remote.outputTokens), ("answer", remote.answer),
            ("outcome", remote.outcome.rawValue), ("applied", remote.applied?.rawValue), ("way", remote.way?.rawValue),
            ("reason", remote.reason),
        ], db)
    }

    /// One row of `table`, its columns named beside their values.
    private static func insert(_ table: String, _ columns: [(String, (any DatabaseValueConvertible)?)], _ db: Database) throws {
        let names = columns.map(\.0).joined(separator: ", ")
        let marks = Array(repeating: "?", count: columns.count).joined(separator: ", ")
        try db.execute(sql: "INSERT INTO \(table) (\(names)) VALUES (\(marks))", arguments: StatementArguments(columns.map(\.1)))
    }

    /// Sorted keys, so the same value is always the same text.
    private static func json(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    // MARK: Reading

    /// The meal of `event`, or nil when the event is not a meal.
    static func meal(_ event: Event, _ db: Database) throws -> RecordedMeal? {
        let id = event.id.uuidString
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM meal WHERE event = ?", arguments: [id]) else { return nil }
        let corrections = try Row.fetchAll(db, sql: "SELECT * FROM meal_correction WHERE event = ? ORDER BY sequence", arguments: [id])
            .map(correction)
        let remote = try Row.fetchOne(db, sql: "SELECT * FROM meal_remote WHERE event = ?", arguments: [id]).map(remote)
        return RecordedMeal(
            event: event, estimate: try estimate(row, id, db), corrections: corrections, remote: remote,
            displayOrientation: try value(row, "meal", "display_orientation")
        )
    }

    private static func estimate(_ row: Row, _ id: String, _ db: Database) throws -> Estimate {
        let models = try Row.fetchAll(db, sql: "SELECT * FROM meal_model WHERE event = ? ORDER BY rowid", arguments: [id]).map { model in
            ModelRun(
                role: try value(model, "meal_model", "role"),
                identity: ModelIdentity(source: try value(model, "meal_model", "source"), version: model["version"])
            )
        }
        var estimate = Estimate(
            path: try value(row, "meal", "path"), photoSize: PixelSize(width: row["photo_width"], height: row["photo_height"]),
            tilt: TiltDeviations(top: row["tilt_deviation_top"], oblique: row["tilt_deviation_oblique"]), models: models,
            foodListVersion: row["food_list_version"], foodDatabaseEdition: row["food_database_edition"], buildStamp: row["build_stamp"]
        )
        estimate.foods = try foods(id, db)
        estimate.totals = Totals(carbohydrate: row["carbohydrate"], mass: row["plate_mass"], fat: row["fat"])
        if let value = row["confidence"] as Double? {
            estimate.confidence = Confidence(value: value, factors: try factors(id, db))
        }
        estimate.tier = try optional(row, "meal", "tier")
        estimate.tierBound = row["tier_bound"]
        estimate.chosen = (row["chosen_method"] as String?).map { MethodName($0) }
        estimate.order = try (row["estimate_order"] as String?).map { try decode(PathOrder.self, $0, "meal.estimate_order") }
        estimate.stereoPoints = row["stereo_points"]
        estimate.depthScaleFactor = row["depth_scale_factor"]
        estimate.ownScale = row["own_scale"]
        estimate.ownScaleReliability = row["own_scale_reliability"]
        if let kind: SurfaceKind = try optional(row, "meal", "surface_kind") {
            estimate.surface = SurfaceFacts(kind: kind, source: row["surface_source"] ?? "", residual: row["surface_residual"])
        }
        estimate.depthCoverage = row["depth_coverage"]
        estimate.degraded = try optional(row, "meal", "degraded")
        estimate.unsupportedLiquid = row["unsupported_liquid"]
        estimate.segmenterInputSide = row["segmenter_input_side"]
        return estimate
    }

    /// The named factors; every one of 6.2 is needed.
    private static func factors(_ id: String, _ db: Database) throws -> ConfidenceFactors {
        let rows = try Row.fetchAll(db, sql: "SELECT name, value FROM meal_factor WHERE event = ?", arguments: [id])
        let named = Dictionary(rows.map { ($0["name"] as String, $0["value"] as Double) }) { first, _ in first }
        let factor = { (name: String) throws -> Double in
            guard let value = named[name] else { throw MealStoreError.unreadable("meal_factor.\(name)") }
            return value
        }
        return ConfidenceFactors(
            segmentation: try factor("segmentation"), view: try factor("view"), scale: try factor("scale"), surface: try factor("surface"),
            occlusion: try factor("occlusion"), tilt: try factor("tilt")
        )
    }

    /// The keys of the list foods the user chose for rows estimated with `key` and `kind`, most recent
    /// first and each once. A payload this build cannot read is passed over.
    static func recentChoices(key: String?, kind: VolumeFood.Kind, _ db: Database) throws -> [String] {
        let payloads = try String.fetchAll(db, sql: """
            SELECT c.payload FROM meal_correction c JOIN meal_food f ON f.event = c.event AND f.number = c.row
            WHERE c.kind = 'food' AND c.author = 'user' AND f.food IS ? AND f.kind = ?
            ORDER BY c.at DESC, c.sequence DESC
            """, arguments: [key, kind.rawValue])
        var keys: [String] = []
        for payload in payloads {
            guard case .food(_, .listed(let chosen), _) = try? decode(Change.self, payload, "meal_correction.payload"),
                  !keys.contains(chosen) else { continue }
            keys.append(chosen)
        }
        return keys
    }

    private static func foods(_ id: String, _ db: Database) throws -> [EstimatedFood] {
        var methods: [Int: [FoodMethod]] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT * FROM meal_food_method WHERE event = ? ORDER BY rowid", arguments: [id]) {
            let calibration = try (optional(row, "meal_food_method", "status") as CalibrationStatus?).map { status in
                CalibrationFactor(factor: row["factor"], status: status, deviceVerified: row["device_verified"] ?? false)
            }
            methods[row["number"], default: []].append(FoodMethod(
                method: MethodName(row["method"]), volume: row["volume"], factor: row["factor"], calibration: calibration
            ))
        }
        var others: [Int: [OtherFood]] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT * FROM meal_food_other WHERE event = ? ORDER BY number, rank", arguments: [id]) {
            // A food this build's list no longer holds cannot be named, so it is left out.
            guard let index = FoodList.keys.firstIndex(of: row["food"]) else { continue }
            others[row["number"], default: []].append(OtherFood(classIndex: index, thousandths: row["thousandths"]))
        }
        return try Row.fetchAll(db, sql: "SELECT * FROM meal_food WHERE event = ? ORDER BY number", arguments: [id]).map { row in
            let number: Int = row["number"]
            return EstimatedFood(
                number: number, origin: try value(row, "meal_food", "origin"), food: row["food"], name: row["name"],
                kind: try value(row, "meal_food", "kind"), volume: row["volume"], mass: row["mass"], carbohydrate: row["carbohydrate"],
                protein: row["protein"], fat: row["fat"], fibre: row["fibre"], energy: row["energy"],
                composition: try (row["composition"] as String?).map { try decode(Composition.self, $0, "meal_food.composition") },
                note: try optional(row, "meal_food", "note"), methods: methods[number] ?? [], others: others[number] ?? []
            )
        }
    }

    private static func correction(_ row: Row) throws -> Correction {
        guard let id = UUID(uuidString: row["id"]) else { throw MealStoreError.unreadable("meal_correction.id") }
        let author: String = row["author"]
        return Correction(
            id: id, at: Date(milliseconds: row["at"]), author: author == "user" ? .user : .model(identifier: author),
            change: try decode(Change.self, row["payload"], "meal_correction.payload")
        )
    }

    private static func remote(_ row: Row) throws -> RemoteRecord {
        RemoteRecord(
            provider: row["provider"], modelIdentifier: row["model_identifier"], tag: row["tag"], wordingVersion: row["wording_version"],
            sentAt: Date(milliseconds: row["sent_at"]), duration: row["duration_ms"], inputTokens: row["input_tokens"],
            outputTokens: row["output_tokens"], answer: row["answer"], outcome: try value(row, "meal_remote", "outcome"),
            applied: try optional(row, "meal_remote", "applied"), way: try optional(row, "meal_remote", "way"), reason: row["reason"]
        )
    }

    /// A column holding one of a type's raw values.
    private static func value<T: RawRepresentable>(_ row: Row, _ table: String, _ column: String) throws -> T where T.RawValue == String {
        guard let value: T = try optional(row, table, column) else { throw MealStoreError.unreadable("\(table).\(column)") }
        return value
    }

    /// A column holding one of a type's raw values, or NULL.
    private static func optional<T: RawRepresentable>(_ row: Row, _ table: String, _ column: String) throws -> T? where T.RawValue == String {
        guard let raw = row[column] as String? else { return nil }
        guard let value = T(rawValue: raw) else { throw MealStoreError.unreadable("\(table).\(column)") }
        return value
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ text: String, _ column: String) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: Data(text.utf8))
        } catch {
            throw MealStoreError.unreadable(column)
        }
    }
}

extension Change {
    /// The kind of change, as the correction's row names it.
    var kind: String {
        switch self {
        case .food: "food"
        case .amount: "amount"
        case .remove: "remove"
        case .restore: "restore"
        case .keepEstimate: "keep_estimate"
        case .add: "add"
        case .portion: "portion"
        case .remote: "remote"
        }
    }

    /// The row it changes; nil for a change to the whole meal.
    public var row: Int? {
        switch self {
        case .food(let row, _, _), .amount(let row, _), .remove(let row), .restore(let row), .keepEstimate(let row), .add(let row, _, _):
            row
        case .portion, .remote:
            nil
        }
    }
}
