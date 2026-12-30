import Foundation
import GRDB
import Platform
import Records

public enum MealStoreError: Error, Equatable {
    /// The meal to correct is not stored.
    case notFound
    /// A stored value this build cannot read, by its column.
    case unreadable(String)
}

/// The one reader and writer of the meal tables (estimation design, Recording a meal).
///
/// The estimate is written once and never updated (8.6); a correction is a row added beside it
/// (10.1). Each write also puts the meal's row summary on its event, so the Records row, the
/// Graph and dosing read the event and none of them folds corrections (8.7, 11.5).
public struct MealStore: Sendable {
    private let storage: Storage
    private let log: EventLog
    private let artefacts: ArtefactStore
    private let foods: FoodDatabase

    /// `log` is the app's one event log, so a meal's changes reach every surface (11.3).
    public init(storage: Storage, log: EventLog, artefacts: ArtefactStore, foods: FoodDatabase) {
        self.storage = storage
        self.log = log
        self.artefacts = artefacts
        self.foods = foods
    }

    // MARK: Writing

    /// Writes the meal event `event`, timed at the top-down photo (8.1), with the estimate, the
    /// review's corrections and the remote record. Called inside the transaction of `recordMeal`.
    public func insert(_ draft: MealDraft, event: UUID, _ db: Database) throws {
        var eventDraft = EventDraft(id: event, type: .meal, time: draft.input.top.takenAt)
        let state = MealState(estimate: draft.estimate, corrections: draft.corrections, database: foods)
        Self.summarise(state, value: &eventDraft.value, detail: &eventDraft.detail)
        try log.insert(eventDraft, in: db)

        let key = event.uuidString
        try Self.write(draft.estimate, key, db)
        for (sequence, correction) in draft.corrections.enumerated() {
            try Self.write(correction, sequence: sequence, key, db)
        }
        if let remote = draft.remote {
            try Self.write(remote, key, db)
        }
    }

    /// Adds the corrections of one action to a recorded meal and brings its event's summary up to
    /// date, in one transaction: a throw leaves the meal as it was.
    public func append(_ corrections: [Correction], to meal: UUID) throws {
        try storage.database.write { db in
            guard let stored = try stored(meal, in: db), var event = try log.event(meal, in: db) else {
                throw MealStoreError.notFound
            }
            for (index, correction) in corrections.enumerated() {
                try Self.write(correction, sequence: stored.corrections.count + index, meal.uuidString, db)
            }
            let state = MealState(estimate: stored.estimate, corrections: stored.corrections + corrections, database: foods)
            Self.summarise(state, value: &event.value, detail: &event.detail)
            try log.update(event, in: db)
        }
    }

    // MARK: Reading

    /// The meal with its masks, or nothing where it is not stored. A mask whose file is absent or
    /// unreadable is empty, so the photo shows without outlines (8.4).
    public func meal(_ id: UUID) throws -> RecordedMeal? {
        guard var meal = try storage.database.read({ try stored(id, in: $0) }) else { return nil }
        let photo = meal.estimate.photoSize
        func mask(_ name: String) -> FoodMask? {
            guard let url = artefacts.url(meal: id, name: name), let png = try? Data(contentsOf: url) else { return nil }
            return try? MealArtefacts.mask(png: png, photo: photo)
        }
        meal.estimate.top = mask(MealArtefacts.topMask) ?? meal.estimate.top
        meal.estimate.oblique = mask(MealArtefacts.obliqueMask)
        return meal
    }

    /// The meal now, and again after each change to a meal; nothing once it is deleted (11.3).
    public func observe(_ id: UUID) -> AsyncStream<RecordedMeal?> {
        AsyncStream { continuation in
            // Subscribed before the first read, so no change between them is missed.
            let changes = log.changes()
            let task = Task {
                // A read that throws sends nothing: the meal shown stays.
                func send() {
                    do {
                        continuation.yield(try meal(id))
                    } catch {}
                }
                send()
                for await change in changes where change.streams.contains(.meal) {
                    send()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The list foods the user chose, in changes of food on recorded meals, for rows estimated as
    /// `food` (nothing is `Unknown food`), most recent first (10.4).
    public func recentChoices(forEstimated food: String?) throws -> [String] {
        let payloads = try storage.database.read { db in
            try String.fetchAll(db, sql: """
                SELECT c.payload FROM meal_correction c JOIN meal_food f ON f.event = c.event AND f.number = c.row
                WHERE c.kind = 'food' AND c.author = 'user' AND f.food IS ? ORDER BY c.at DESC, c.sequence DESC
                """, arguments: [food])
        }
        return try payloads.compactMap { payload in
            if case .food(_, .listed(let key), _) = try Self.decode(payload, "payload") as Change { key } else { nil }
        }
    }

    // MARK: The summary

    /// What the meal's event shows of it: the displayed total as `value`, and the plate mass, the
    /// names of the foods in the totals, each once and in row order, `corrected`, the model tag and the tier as
    /// `detail` keys. The two figures are whole grams, as every surface shows them. A key with
    /// no value is absent.
    static func summarise(_ state: MealState, value: inout Double?, detail: inout Detail) {
        let totals = state.totals
        value = totals.carbohydrate?.rounded()
        detail["plate_g"] = totals.plateMass.map { .number($0.rounded()) }
        detail[Self.foodsKey] = .array(state.foodNames.map { .string($0) })
        detail["corrected"] = .bool(state.corrected)
        detail["tag"] = state.modelTag.map { .string($0) }
        detail["tier"] = (state.estimate.tier?.rawValue).map { .string($0) }
    }

    fileprivate static let foodsKey = "foods"

    // MARK: Rows out

    private static func write(_ estimate: Estimate, _ key: String, _ db: Database) throws {
        try insert(into: "meal", [
            "event": key, "path": estimate.path.rawValue, "chosen_method": estimate.chosenMethod?.rawValue,
            "estimate_order": try json(estimate.order),
            "carbohydrate": estimate.totals.carbohydrate, "plate_mass": estimate.totals.plateMass, "fat": estimate.totals.fat,
            "confidence": estimate.confidence, "tier": estimate.tier?.rawValue,
            "segmentation_factor": estimate.segmentationFactor, "geometry_factor": estimate.geometryFactor,
            "tilt_deviation_top": estimate.tiltDeviationTop, "tilt_deviation_oblique": estimate.tiltDeviationOblique,
            "tier_bound": estimate.tierBound,
            "surface_kind": estimate.surface?.kind.rawValue, "surface_source": estimate.surface?.source,
            "surface_residual": estimate.surface?.residual,
            "depth_coverage": estimate.depthCoverage, "depth_scale_factor": estimate.depthScaleFactor,
            "own_scale": estimate.ownScale, "own_scale_reliability": estimate.ownScaleReliability,
            "stereo_points": estimate.stereoPoints, "degraded": estimate.degraded?.rawValue,
            "unsupported_liquid": estimate.unsupportedLiquid, "stub": estimate.stub,
            "food_list_version": estimate.foodListVersion, "food_database_edition": estimate.foodDatabaseEdition,
            "build_stamp": estimate.buildStamp, "segmenter_input_side": estimate.segmenterInputSide,
            "photo_width": estimate.photoSize.width, "photo_height": estimate.photoSize.height,
        ], db)
        for model in estimate.models {
            try insert(into: "meal_model", [
                "event": key, "role": model.role.rawValue, "source": model.identity.source.rawValue, "version": model.identity.version,
            ], db)
        }
        for factor in estimate.factors {
            try insert(into: "meal_factor", ["event": key, "name": factor.name, "value": factor.value], db)
        }
        for food in estimate.foods {
            try insert(into: "meal_food", [
                "event": key, "number": food.number, "origin": food.origin.rawValue, "food": food.food, "name": food.name,
                "kind": food.kind.rawValue, "volume": food.volume, "mass": food.mass, "carbohydrate": food.carbohydrate,
                "protein": food.protein, "fat": food.fat, "fibre": food.fibre, "energy": food.energy, "density": food.density,
                "composition": try food.composition.map(json), "note": food.note?.rawValue,
            ], db)
            for method in food.methods {
                try insert(into: "meal_food_method", [
                    "event": key, "number": food.number, "method": method.method.rawValue, "volume": method.volume,
                    "factor": method.factor, "status": method.status?.rawValue, "device_verified": method.deviceVerified,
                ], db)
            }
            for (rank, other) in food.others.enumerated() {
                try insert(into: "meal_food_other", [
                    "event": key, "number": food.number, "rank": rank + 1, "food": FoodList.channelNames[other.index],
                    "thousandths": other.thousandths,
                ], db)
            }
        }
    }

    private static func write(_ correction: Correction, sequence: Int, _ key: String, _ db: Database) throws {
        try insert(into: "meal_correction", [
            "event": key, "sequence": sequence, "id": correction.id.uuidString, "at": correction.at.milliseconds,
            "author": correction.author.stored, "kind": correction.change.kind, "row": correction.change.row,
            "payload": try json(correction.change),
        ], db)
    }

    private static func write(_ remote: RemoteRecord, _ key: String, _ db: Database) throws {
        try insert(into: "meal_remote", [
            "event": key, "provider": remote.provider, "model_identifier": remote.modelIdentifier, "tag": remote.tag,
            "wording_version": remote.wordingVersion, "sent_at": remote.sentAt.milliseconds, "duration_ms": remote.durationMs,
            "input_tokens": remote.inputTokens, "output_tokens": remote.outputTokens, "answer": remote.answer,
            "outcome": remote.outcome.rawValue, "applied": remote.applied?.rawValue, "way": remote.way?.rawValue,
            "reason": remote.reason,
        ], db)
    }

    /// One row, each column beside its value. An absent value is stored as NULL.
    private static func insert(into table: String, _ values: KeyValuePairs<String, (any DatabaseValueConvertible)?>, _ db: Database) throws {
        let columns = values.map(\.key).joined(separator: ", ")
        let marks = Array(repeating: "?", count: values.count).joined(separator: ", ")
        try db.execute(sql: "INSERT INTO \(table) (\(columns)) VALUES (\(marks))", arguments: StatementArguments(values.map(\.value)))
    }

    // MARK: Rows in

    /// The meal as the database holds it: everything but the masks, which are files.
    private func stored(_ id: UUID, in db: Database) throws -> RecordedMeal? {
        guard let estimate = try Self.estimate(id, in: db) else { return nil }
        let key = id.uuidString
        let corrections = try Row.fetchAll(db, sql: "SELECT * FROM meal_correction WHERE event = ? ORDER BY sequence", arguments: [key])
            .map(Self.correction)
        let remote = try Row.fetchOne(db, sql: "SELECT * FROM meal_remote WHERE event = ?", arguments: [key]).map(Self.remote)
        return RecordedMeal(id: id, estimate: estimate, corrections: corrections, remote: remote)
    }

    /// The meal's estimate as the database holds it, for a reader that takes it with rows of its
    /// own in one read: its masks are empty.
    public static func estimate(_ id: UUID, in db: Database) throws -> Estimate? {
        let key = id.uuidString
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM meal WHERE event = ?", arguments: [key]) else { return nil }
        func rows(_ table: String) throws -> [Row] {
            try Row.fetchAll(db, sql: "SELECT * FROM \(table) WHERE event = ? ORDER BY rowid", arguments: [key])
        }
        let methods = Dictionary(grouping: try rows("meal_food_method")) { $0["number"] as Int }
        let others = Dictionary(grouping: try rows("meal_food_other")) { $0["number"] as Int }
        let photoSize = PixelSize(width: row["photo_width"], height: row["photo_height"])

        return Estimate(
            path: try Self.raw(row, "path"), foods: try rows("meal_food").map { food in
                let number: Int = food["number"]
                return try Self.food(food, methods: methods[number] ?? [], others: others[number] ?? [])
            },
            chosenMethod: (row["chosen_method"] as String?).map { MethodName($0) },
            order: try Self.decode(row, "estimate_order"),
            totals: Totals(carbohydrate: row["carbohydrate"], plateMass: row["plate_mass"], fat: row["fat"]),
            confidence: row["confidence"], tier: try Self.optionalRaw(row, "tier"), tierBound: row["tier_bound"],
            segmentationFactor: row["segmentation_factor"], geometryFactor: row["geometry_factor"],
            factors: try rows("meal_factor").map { ConfidenceFactor(name: $0["name"], value: $0["value"]) },
            tiltDeviationTop: row["tilt_deviation_top"], tiltDeviationOblique: row["tilt_deviation_oblique"],
            surface: try (Self.optionalRaw(row, "surface_kind") as SurfaceKind?).map {
                SurfaceFacts(kind: $0, source: row["surface_source"], residual: row["surface_residual"])
            },
            depthCoverage: row["depth_coverage"], depthScaleFactor: row["depth_scale_factor"], ownScale: row["own_scale"],
            ownScaleReliability: row["own_scale_reliability"], stereoPoints: row["stereo_points"],
            degraded: try Self.optionalRaw(row, "degraded"), unsupportedLiquid: row["unsupported_liquid"], stub: row["stub"],
            models: try rows("meal_model").map {
                RecordedModel(role: try Self.raw($0, "role"), identity: ModelIdentity(source: try Self.raw($0, "source"), version: $0["version"]))
            },
            foodListVersion: row["food_list_version"], foodDatabaseEdition: row["food_database_edition"],
            buildStamp: row["build_stamp"], segmenterInputSide: row["segmenter_input_side"], photoSize: photoSize,
            top: FoodMask(size: PixelSize(width: 0, height: 0), photo: photoSize, classes: []), oblique: nil
        )
    }

    private static func food(_ row: Row, methods: [Row], others: [Row]) throws -> EstimatedFood {
        EstimatedFood(
            number: row["number"], origin: try raw(row, "origin"), food: row["food"], name: row["name"], kind: try raw(row, "kind"),
            volume: row["volume"], mass: row["mass"], carbohydrate: row["carbohydrate"], protein: row["protein"], fat: row["fat"],
            fibre: row["fibre"], energy: row["energy"],
            composition: try (row["composition"] as String?).map { try decode($0, "composition") },
            note: try optionalRaw(row, "note"),
            methods: try methods.map {
                FoodMethod(
                    method: MethodName($0["method"] as String), volume: $0["volume"], factor: $0["factor"],
                    status: try optionalRaw($0, "status"), deviceVerified: $0["device_verified"]
                )
            },
            others: try others.map { other in
                guard let index = FoodList.channelNames.firstIndex(of: other["food"] as String) else {
                    throw MealStoreError.unreadable("food")
                }
                return OtherFood(index: index, thousandths: other["thousandths"])
            }
        )
    }

    private static func correction(_ row: Row) throws -> Correction {
        guard let id = UUID(uuidString: row["id"]) else { throw MealStoreError.unreadable("id") }
        return Correction(
            id: id, at: Date(milliseconds: row["at"]), author: Author(stored: row["author"]), change: try decode(row, "payload")
        )
    }

    private static func remote(_ row: Row) throws -> RemoteRecord {
        RemoteRecord(
            provider: row["provider"], modelIdentifier: row["model_identifier"], tag: row["tag"],
            wordingVersion: row["wording_version"], sentAt: Date(milliseconds: row["sent_at"]), durationMs: row["duration_ms"],
            inputTokens: row["input_tokens"], outputTokens: row["output_tokens"], answer: row["answer"],
            outcome: try raw(row, "outcome"), applied: try optionalRaw(row, "applied"), way: try optionalRaw(row, "way"),
            reason: row["reason"]
        )
    }

    // MARK: Values

    private static func raw<T: RawRepresentable>(_ row: Row, _ column: String) throws -> T where T.RawValue == String {
        guard let value = T(rawValue: row[column]) else { throw MealStoreError.unreadable(column) }
        return value
    }

    private static func optionalRaw<T: RawRepresentable>(_ row: Row, _ column: String) throws -> T? where T.RawValue == String {
        guard let stored = row[column] as String? else { return nil }
        guard let value = T(rawValue: stored) else { throw MealStoreError.unreadable(column) }
        return value
    }

    /// Sorted keys, so the same value always gives the same text.
    private static func json(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private static func decode<T: Decodable>(_ row: Row, _ column: String) throws -> T {
        try decode(row[column] as String, column)
    }

    private static func decode<T: Decodable>(_ text: String, _ column: String) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: Data(text.utf8))
        } catch {
            throw MealStoreError.unreadable(column)
        }
    }
}

extension Event {
    /// The names of a meal's foods, as its summary holds them; none for any other event.
    public var foodNames: [String] {
        guard case .array(let foods) = detail[MealStore.foodsKey] else { return [] }
        return foods.compactMap { if case .string(let name) = $0 { name } else { nil } }
    }
}

extension Author {
    /// `user`, or a remote model's exact identifier (10.1).
    var stored: String {
        switch self {
        case .user: "user"
        case .model(let identifier): identifier
        }
    }

    init(stored: String) {
        self = stored == "user" ? .user : .model(identifier: stored)
    }
}

extension Change {
    /// The change's case, as `meal_correction.kind` holds it.
    var kind: String {
        switch self {
        case .food: "food"
        case .amount: "amount"
        case .remove: "remove"
        case .restore: "restore"
        case .keepEstimate: "keepEstimate"
        case .add: "add"
        case .portion: "portion"
        case .split: "split"
        case .merge: "merge"
        case .remote: "remote"
        }
    }

    /// The row the change is to; nothing for one to the whole meal or to several rows.
    var row: Int? {
        switch self {
        case .food(let row, _, _), .amount(let row, _), .remove(let row), .restore(let row), .keepEstimate(let row), .add(let row, _, _): row
        case .portion, .split, .merge, .remote: nil
        }
    }
}
