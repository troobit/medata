import Foundation
import GRDB
import Platform
import Records
@testable import Estimation

/// A database in a temporary directory holding Records' schema and estimation's, with a `MealStore`
/// over it. Removed when the test ends.
final class MealDatabase {
    let directory = FileManager.default.temporaryDirectory.appending(path: "MealStoreTests-\(UUID())")
    let storage: Storage
    let log: EventLog
    let store: MealStore

    init(foods: FoodDatabase = Estimates.database) throws {
        storage = try Storage(directory: directory, schema: [EventLog.schema, EstimationSchema.create])
        log = EventLog(storage: storage)
        store = MealStore(storage: storage, log: log, foodDatabase: foods)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The synchronous write, which an asynchronous test can call with a closure that is not sendable.
    @discardableResult
    func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    /// The meal's event and rows in one transaction, as `recordMeal` writes them.
    func insert(_ draft: MealDraft) throws {
        try write { try store.insert(draft, event: draft.id, $0) }
    }

    func event(_ id: UUID) throws -> Event? {
        try read { try log.event(id, in: $0) }
    }

    /// The rows in `event` and in each of estimation's tables, by table.
    func counts() throws -> [String: Int] {
        try read { db in
            var counts: [String: Int] = [:]
            for table in ["event"] + EstimationSchema.tables {
                counts[table] = try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)")
            }
            return counts
        }
    }

    /// One table's row for the meal.
    func row(_ table: String, _ meal: UUID, where condition: String = "1") throws -> Row? {
        try read { try Row.fetchOne($0, sql: "SELECT * FROM \(table) WHERE event = ? AND \(condition)", arguments: [meal.uuidString]) }
    }
}

/// Meal drafts as the review holds them.
enum MealDrafts {
    static let bundled = ModelIdentity(source: .bundled, version: "a1b2c3d4e5f6")

    /// A 2-view estimate holding a value in every field of 8.2: white rice 200 cm³, chicken 100 cm³
    /// and an `Unknown food` of 50 cm³, by `depth` and `own`, with a blend in the order, a bound and
    /// a calibrated factor on the rice. The masks are set; they are files, not rows.
    static func estimate() -> Estimate {
        let database = Estimates.calibrating("white_rice", ["depth": CalibrationFactor(factor: 1.1, status: .calibrated, deviceVerified: true)])
        let order = PathOrder(
            entries: [
                .method(.depth),
                .blend(MethodName("depth+own"), weights: [BlendWeight(method: .depth, weight: 0.5), BlendWeight(method: .own, weight: 0.5)]),
                .method(.own), .remote(modelIdentifier: "claude-sonnet-5-5", way: .named),
            ],
            bounds: ["depth": 0.18, "remote:claude-sonnet-5-5:named": 0.22], setByUser: false
        )
        var estimate = Estimates.make(
            [(Scores.rice, 200), (Scores.chicken, 100), (Scores.unknown, 50)], order: order, notes: [2: .topDownOnly],
            unsupportedLiquid: true, database: database
        )
        estimate.path = .twoView
        estimate.tilt = TiltDeviations(top: 1.25, oblique: 3.5)
        estimate.models = [
            ModelRun(role: .segmenter, identity: bundled),
            ModelRun(role: .reconstruction, identity: ModelIdentity(source: .bundled, version: "0f1e2d3c4b5a")),
            ModelRun(role: .depthCompletion, identity: ModelIdentity(source: .host, version: "9a8b7c6d5e4f")),
        ]
        estimate.confidence = Confidence(
            value: 0.71, factors: ConfidenceFactors(segmentation: 0.92, view: 1, scale: 0.95, surface: 0.8, occlusion: 1, tilt: 0.99)
        )
        estimate.tier = .moderate
        estimate.tierBound = 0.18
        estimate.stereoPoints = 24
        estimate.depthScaleFactor = 1.04
        estimate.ownScale = 0.48
        estimate.ownScaleReliability = 0.7
        estimate.surface = SurfaceFacts(kind: .surrounding, source: "depth", residual: 1.5)
        estimate.depthCoverage = 0.92
        estimate.segmenterInputSide = 641
        estimate.foods[0].others = [OtherFood(classIndex: Scores.brownRice, thousandths: 120), OtherFood(classIndex: Scores.pasta, thousandths: 41)]
        estimate.topMask = Scores.mask(width: 8, height: 6) { x, _ in x < 4 ? Scores.rice : Scores.background }
        estimate.obliqueMask = Scores.mask(width: 8, height: 6) { _, y in y < 3 ? Scores.rice : Scores.background }
        return estimate
    }

    /// The estimate as the store gives it back: without its masks or the scale kept for the remote request.
    static func stored(_ estimate: Estimate) -> Estimate {
        var estimate = estimate
        estimate.topMask = nil
        estimate.obliqueMask = nil
        estimate.scaleAtSurface = nil
        return estimate
    }

    static let remote = RemoteRecord(
        provider: "anthropic", modelIdentifier: "claude-sonnet-5-5", tag: "sonnet5.5", wordingVersion: "1",
        sentAt: Captures.at + 2, duration: 4180, inputTokens: 1520, outputTokens: 210,
        answer: #"{"foods":[{"number":1,"name":"Basmati rice","closest":"white_rice","grams":150,"carbohydrate":42}]}"#,
        outcome: .answered, applied: .order, way: .named, reason: nil
    )

    /// The corrections a review might hold: a model's answer, a change of food, an amount and a portion.
    static func corrections() -> [Correction] {
        let answer = RemoteAnswer(
            foods: [RemoteFood(number: 1, name: "Basmati rice", closest: "white_rice", grams: 150, carbohydrate: 42, outline: nil)], added: []
        )
        return [
            Estimates.model(RemoteApplication(way: .named, tag: "sonnet5.5", answer: answer)),
            Estimates.user(.food(row: 2, to: .listed("pork"), from: .shortlist(position: 2, heading: .suggested))),
            Estimates.user(.amount(row: 1, grams: 120)),
            Estimates.user(.portion(.half)),
        ]
    }

    /// The full estimate on a 2-view capture, with `corrections` and `remote`.
    static func draft(corrections: [Correction] = corrections(), remote: RemoteRecord? = remote) -> MealDraft {
        MealDraft(input: Captures.input(.twoView), estimate: estimate(), corrections: corrections, remote: remote)
    }
}
