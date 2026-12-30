import Foundation
import GRDB
import Platform
import Records
import Synchronization
import Testing
@testable import Estimation
@testable import MedataKit

/// `MealRecorder.recordMeal` and a recorded meal's deletion (estimation 3.9, 8.1, 8.3 to 8.5, 8.8;
/// estimation design, Recording a meal).
@MainActor
final class MealRecorderTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "MealRecorderTests-\(UUID())")
    private let suite = "MealRecorderTests-\(UUID())"
    private let storage: Storage
    private let eventLog: EventLog
    private let artefacts: ArtefactStore
    private let meals: MealStore
    private let recorder: MealRecorder
    private let deletion: RecordDeletion
    private let lines = Lines()
    private let takenAt = Date(milliseconds: 1_800_000_000_000)

    init() throws {
        storage = try Storage(directory: directory, schema: Schema.all)
        eventLog = EventLog(storage: storage)
        artefacts = ArtefactStore(directory: directory)
        let foods = FoodDatabase(edition: "test", foodListVersion: FoodList.version, sources: [], calibration: nil, licence: [], foods: [])
        meals = MealStore(storage: storage, log: eventLog, artefacts: artefacts, foods: foods)
        let lines = lines
        recorder = MealRecorder(
            storage: storage, meals: meals, artefacts: artefacts,
            log: Log(category: "Capture") { level, line in lines.add("\(level) \(line)") }
        )
        deletion = RecordDeletion(
            storage: storage, log: eventLog, artefacts: artefacts,
            developerMode: DeveloperMode(defaults: try #require(UserDefaults(suiteName: suite))),
            exportDirectory: directory.appending(path: "tmp/export", directoryHint: .isDirectory)
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // MARK: Recording

    @Test func recordWritesOneMealEventTimedAtTheTopDownPhotoWithTheEstimateCorrectionsAndRemoteRecord() async throws {
        let corrections = [Correction(at: takenAt + 9, change: .amount(row: 1, grams: 200)), Correction(at: takenAt + 10, change: .portion(.half))]
        let remote = RemoteRecord(
            provider: "anthropic", modelIdentifier: "claude-sonnet-5-5", tag: "sonnet5.5", wordingVersion: "1", sentAt: takenAt + 2,
            durationMs: 900, outcome: .timeout
        )
        let draft = draft(corrections: corrections, remote: remote)
        #expect(try files().isEmpty && rows("event") == 0)

        let meal = try await recorder.recordMeal(draft) { db in
            try db.execute(sql: "CREATE TABLE weighed (meal TEXT NOT NULL)")
            try db.execute(sql: "INSERT INTO weighed (meal) VALUES (?)", arguments: [draft.input.attempt.uuidString])
        }

        #expect(meal == draft.input.attempt)
        let events = try await storage.database.read { [eventLog] db in
            try eventLog.events(in: [.meal], from: .distantPast, to: .distantFuture, in: db)
        }
        #expect(events.map(\.id) == [meal])
        #expect(events.first?.time == takenAt)
        // 200 g of rice at 28 g per 100 g, half eaten.
        #expect(events.first?.value == 28)
        #expect(events.first?.detail["plate_g"] == .number(100))
        #expect(events.first?.detail["corrected"] == .bool(true))
        let stored = try #require(try meals.meal(meal))
        #expect(stored.estimate == draft.estimate)
        #expect(stored.corrections == corrections)
        #expect(stored.remote == remote)
        #expect(try rows("weighed") == 1)
        #expect(lines.all.isEmpty)
    }

    @Test func theArtefactsAreThePhotoTheDepthFileAndTheMaskMeasuredFrom() async throws {
        let draft = draft()
        let meal = try await recorder.recordMeal(draft)

        #expect(try files() == ["top.depth", "top.heic", "top.mask.png"])
        #expect(try file(meal, "top.heic") == draft.input.top.photo)
        let depth = [UInt8](try file(meal, "top.depth"))
        #expect(depth.count == 36)
        #expect(Array(depth[0..<16]) == [2, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        // 350 mm, then a pixel with no distance, least significant byte first.
        #expect(Array(depth[16..<20]) == [0x00, 0x00, 0xAF, 0x43])
        let second = depth[20..<24].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        #expect(Float(bitPattern: second).isNaN)
        #expect(Array(depth[32...]) == [2, 0, 1, 2])
        let png = try file(meal, "top.mask.png")
        #expect([UInt8](png[16..<26]) == [0, 0, 0, 3, 0, 0, 0, 2, 8, 0])
        #expect(try MealArtefacts.mask(png: png, photo: draft.estimate.photoSize) == draft.estimate.top)
    }

    @Test func aPhoneThatGaveNoDepthLeavesNoDepthFile() async throws {
        try await recorder.recordMeal(draft(depth: false))
        #expect(try files() == ["top.heic", "top.mask.png"])
    }

    @Test func anArtefactThatCannotBeWrittenIsLoggedAndTheMealIsStillRecorded() async throws {
        let draft = draft()
        // A file of that name is there already, so the photo's write throws (platform 1.3).
        try artefacts.write(Data("other".utf8), meal: draft.input.attempt, name: "top.heic")

        let meal = try await recorder.recordMeal(draft)

        #expect(lines.all == ["error event=artefact.failed id=\(meal.uuidString) code=top.heic"])
        #expect(try files() == ["top.depth", "top.heic", "top.mask.png"])
        #expect(try meals.meal(meal)?.estimate == draft.estimate)
    }

    @Test func aTransactionThatThrowsRemovesTheArtefactsAndLeavesNoRow() async throws {
        struct Refused: Error {}
        let draft = draft(corrections: [Correction(at: takenAt + 9, change: .portion(.half))])
        let seen = Mutex<[String]>([])
        let artefacts = artefacts

        await #expect(throws: Refused.self) {
            try await self.recorder.recordMeal(draft) { _ in
                // Every file is written before the transaction commits.
                seen.withLock { $0 = artefacts.files(meal: draft.input.attempt).map(\.lastPathComponent).sorted() }
                throw Refused()
            }
        }

        #expect(seen.withLock { $0 } == ["top.depth", "top.heic", "top.mask.png"])
        #expect(try files().isEmpty)
        #expect(artefacts.mealsWithFiles().isEmpty)
        for table in EstimationSchema.tables + ["event"] {
            #expect(try rows(table) == 0, "\(table)")
        }
    }

    // MARK: Deletion

    @Test func deletingTheMealsEventLeavesNoRowAndNoFileOfTheMeal() async throws {
        let remote = RemoteRecord(
            provider: "anthropic", modelIdentifier: "claude-sonnet-5-5", tag: "sonnet5.5", wordingVersion: "1", sentAt: takenAt + 2,
            durationMs: 900, outcome: .timeout
        )
        let meal = try await recorder.recordMeal(draft(corrections: [Correction(at: takenAt + 9, change: .portion(.half))], remote: remote))
        let kept = try await recorder.recordMeal(draft())
        for table in EstimationSchema.tables {
            #expect(try rows(table) > 0, "\(table)")
        }
        let stored = try await storage.database.read { [eventLog] in try eventLog.event(meal, in: $0) }
        let seq = try #require(stored).seq

        #expect(try await deletion.delete(.rows(events: [seq], readings: [])) == 1)
        await deletion.settled()

        for table in EstimationSchema.tables {
            let count = try await storage.database.read { db in
                try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table) WHERE event = ?", arguments: [meal.uuidString])
            }
            #expect(count == 0, "\(table)")
        }
        #expect(try meals.meal(meal) == nil)
        #expect(artefacts.mealsWithFiles() == [kept])
        #expect(try meals.meal(kept) != nil)
    }

    // MARK: Fixture

    /// One row of rice, 100 g with 28 g of carbohydrate, on a 3 × 2 mask; the top-down frame has a 2 × 2 depth map.
    private func draft(corrections: [Correction] = [], remote: RemoteRecord? = nil, depth: Bool = true) -> MealDraft {
        let photo = PixelSize(width: 6, height: 4)
        let lens = LensParameters(fx: 300, fy: 300, cx: 3, cy: 2, size: photo)
        let depthSize = PixelSize(width: 2, height: 2)
        let top = CapturedFrame(
            role: .topDown, takenAt: takenAt, photo: Data((0..<48).map { UInt8($0) }), size: photo, lens: lens,
            pose: CameraPose(worldFromCamera: .identity),
            depth: depth ? DepthMap(size: depthSize, lens: lens.scaled(to: depthSize), millimetres: [350, .nan, 351, 349], confidence: [2, 0, 1, 2]) : nil,
            sessionGeneration: 1, displayOrientation: .right
        )
        let input = CaptureInput(
            attempt: UUID(), path: .oneView, top: top, oblique: nil, card: nil,
            settings: CaptureSettings(path: .oneView, hasDepthSensor: depth, obliqueTiltUnlocked: false)
        )
        func sourced(_ value: Double) -> Sourced<Double> { Sourced(value: value, source: "test", conversion: nil) }
        let composition = Composition(Food(
            id: "white_rice", name: "White rice", kind: .solid, density: sourced(0.8), energy: sourced(540), carbohydrate: sourced(28),
            protein: sourced(2.6), fat: sourced(0.3), fibre: sourced(0.4), serving: nil, usual: nil, calibration: [:]
        ))
        let rice = EstimatedFood(
            number: 1, origin: .device, food: "white_rice", name: "White rice", kind: .solid, volume: 125, mass: 100, carbohydrate: 28,
            protein: 2.6, fat: 0.3, fibre: 0.4, energy: 540, composition: composition, note: nil,
            methods: [FoodMethod(method: .depth, volume: 125, factor: 1, status: nil, deviceVerified: nil)],
            others: [OtherFood(index: 1, thousandths: 120)]
        )
        let estimate = Estimate(
            path: .oneView, foods: [rice], chosenMethod: .depth, order: .default, totals: Totals(carbohydrate: 28, plateMass: 100, fat: 0.3),
            confidence: 0.8, tier: .high, tierBound: nil, segmentationFactor: 0.8, geometryFactor: 0.8,
            factors: [ConfidenceFactor(name: "segmentation", value: 0.8)], tiltDeviationTop: 1.5, tiltDeviationOblique: nil,
            surface: SurfaceFacts(kind: .resting, source: "depth", residual: 1.2), depthCoverage: 0.9, depthScaleFactor: nil, ownScale: nil,
            ownScaleReliability: nil, stereoPoints: nil, degraded: nil, unsupportedLiquid: false, stub: true,
            models: [RecordedModel(.segmenter, .stub, "stub-1")], foodListVersion: FoodList.version, foodDatabaseEdition: "test",
            buildStamp: "test", segmenterInputSide: 641, photoSize: photo,
            top: FoodMask(
                size: PixelSize(width: 3, height: 2), photo: photo,
                classes: [FoodList.background, 0, 0, FoodList.background, 0, FoodList.unknownFood].map { UInt8($0) }
            ), oblique: nil
        )
        return MealDraft(estimate: estimate, input: input, corrections: corrections, remote: remote)
    }

    /// The names of every file of every meal.
    private func files() throws -> [String] {
        artefacts.mealsWithFiles().flatMap { artefacts.files(meal: $0) }.map(\.lastPathComponent).sorted()
    }

    private func file(_ meal: UUID, _ name: String) throws -> Data {
        try Data(contentsOf: try #require(artefacts.url(meal: meal, name: name)))
    }

    private func rows(_ table: String) throws -> Int {
        try storage.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table)") ?? 0 }
    }
}

private final class Lines: Sendable {
    private let held = Mutex<[String]>([])

    func add(_ line: String) {
        held.withLock { $0.append(line) }
    }

    var all: [String] {
        held.withLock { $0 }
    }
}
