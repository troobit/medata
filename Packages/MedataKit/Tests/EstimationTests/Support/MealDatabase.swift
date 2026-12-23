import Foundation
import GRDB
import Platform
import Records
import Testing
@testable import Estimation

/// A database in a temporary directory with Records' schema and Estimation's, and a `MealStore`
/// on it. The directory is removed when the test ends.
final class MealDatabase {
    let directory = FileManager.default.temporaryDirectory.appending(path: "EstimationTests-\(UUID())")
    let storage: Storage
    let log: EventLog
    let artefacts: ArtefactStore
    let foods: FoodDatabase
    let store: MealStore

    init() throws {
        storage = try Storage(directory: directory, schema: [EventLog.schema, EstimationSchema.create])
        log = EventLog(storage: storage)
        artefacts = ArtefactStore(directory: directory)
        foods = try Fixtures.foodDatabase()
        store = MealStore(storage: storage, log: log, artefacts: artefacts, foods: foods)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    /// Records the draft as its attempt's meal.
    func record(_ draft: MealDraft) throws {
        try write { try store.insert(draft, event: draft.input.attempt, $0) }
    }

    func event(_ id: UUID) throws -> Event? {
        try read { try log.event(id, in: $0) }
    }

    func count(_ table: String) throws -> Int {
        try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table)") ?? 0 }
    }
}

extension TestMeal {
    /// 2027-01-15 08:00:00 UTC, a whole millisecond, as a stored time is.
    static let takenAt = Date(milliseconds: 1_800_000_000_000)

    /// A capture's input with a 4 × 3 depth map on the top-down frame.
    static func input(attempt: UUID = UUID(), path: CapturePath = .oneView, depth: Bool = true, card: CardCorners? = nil) -> CaptureInput {
        let size = PixelSize(width: 8, height: 6)
        let camera = SceneCamera.looking(from: 350, tilt: 0, size: size, focal: 300)
        let depthSize = PixelSize(width: 4, height: 3)
        func frame(_ role: PhotoRole) -> CapturedFrame {
            CapturedFrame(
                role: role, takenAt: role == .topDown ? takenAt : takenAt + 4, photo: Data((0..<64).map { UInt8($0) + (role == .topDown ? 0 : 100) }),
                size: size, lens: camera.lens, pose: camera.pose,
                depth: depth && role == .topDown ? DepthMap(
                    size: depthSize, lens: camera.lens.scaled(to: depthSize),
                    millimetres: [350, 349.5, .nan, 351, 350, 350, 320.25, .nan, 350, 350, 350, 350],
                    confidence: [2, 2, 0, 1, 2, 2, 2, 0, 2, 2, 2, 2]
                ) : nil,
                sessionGeneration: 1, displayOrientation: .right
            )
        }
        return CaptureInput(
            attempt: attempt, path: path, top: frame(.topDown), oblique: path == .twoView ? frame(.oblique) : nil, card: card,
            settings: CaptureSettings(path: path, hasDepthSensor: depth, obliqueTiltUnlocked: false)
        )
    }

    /// An estimate that fills every table: rice by two methods under a blend, chicken, and an
    /// `Unknown food` with no mass; three models, three factors, other foods and a 4 × 3 mask.
    static func fullEstimate(in database: FoodDatabase) -> Estimate {
        let blend = MethodName("depth+fused")
        let order = PathOrder(
            entries: [.blend(blend, weights: [.depth: 0.25, .fused: 0.75]), .method(.depth), .remote("claude-sonnet-5-5", way: .named)],
            bounds: ["depth+fused": 0.18], setByUser: false
        )
        var rice = food(1, "white_rice", volumes: [(.depth, 100), (.fused, 110), (.own, nil)], chosen: blend, order: order, in: database)
        rice.others = [OtherFood(index: 1, thousandths: 212), OtherFood(index: 2, thousandths: 87)]
        var milk = food(2, "milk", volumes: [(.depth, 60), (.fused, 62)], chosen: blend, order: order, note: .liquidMeasured, in: database)
        milk.others = [OtherFood(index: FoodList["coffee"], thousandths: 40)]
        let unknown = food(3, nil, volumes: [(.depth, 90), (.fused, 90)], chosen: blend, order: order, in: database)
        var estimate = estimate([rice, milk, unknown], chosen: blend, order: order, in: database)
        estimate.tier = .moderate
        estimate.tierBound = 0.18
        estimate.factors = [
            ConfidenceFactor(name: "segmentation", value: 0.8), ConfidenceFactor(name: "view", value: 0.9),
            ConfidenceFactor(name: "scale", value: 0.7),
        ]
        estimate.models = [
            RecordedModel(.segmenter, .bundled, "seg-1"), RecordedModel(.reconstruction, .host, "rec-2"),
            RecordedModel(.depthCompletion, .bundled, "pda-3"),
        ]
        estimate.depthScaleFactor = 1.31
        estimate.ownScale = 0.77
        estimate.ownScaleReliability = 0.4
        estimate.buildStamp = "2026-12-23 abc1234"
        estimate.photoSize = PixelSize(width: 8, height: 6)
        let (none, second, third) = (FoodList.background, FoodList["milk"], FoodList.unknownFood)
        estimate.top = FoodMask(
            size: PixelSize(width: 4, height: 3), photo: estimate.photoSize,
            classes: [none, 0, 0, none, second, 0, third, none, second, FoodList.unsupportedLiquid, third, none].map { UInt8($0) }
        )
        return estimate
    }

    /// The estimate as the database alone holds it: the masks are files.
    static func withoutMasks(_ estimate: Estimate) -> Estimate {
        var estimate = estimate
        estimate.top = FoodMask(size: PixelSize(width: 0, height: 0), photo: estimate.photoSize, classes: [])
        estimate.oblique = nil
        return estimate
    }

    static func remoteRecord(applied: RemoteApplied? = .order) -> RemoteRecord {
        RemoteRecord(
            provider: "anthropic", modelIdentifier: "claude-sonnet-5-5", tag: "sonnet5.5", wordingVersion: "1",
            sentAt: takenAt + 2, durationMs: 4200, inputTokens: 1800, outputTokens: 240, answer: "{\"foods\":[]}", outcome: .answered,
            applied: applied, way: applied == nil ? nil : .whole
        )
    }
}
