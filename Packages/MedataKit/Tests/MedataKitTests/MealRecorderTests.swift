import Estimation
import Foundation
import GRDB
import ImageIO
import Platform
import Records
import Testing
@testable import MedataKit

/// `MealRecorder.recordMeal`, the write behind `Record`, and the meal's files (estimation 3.9, 8.1,
/// 8.3 to 8.5, 8.8).
@MainActor
final class MealRecorderTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "MealRecorderTests-\(UUID())")
    private let suite = "MealRecorderTests-\(UUID())"
    private let storage: Storage
    private let log: EventLog
    private let artefacts: ArtefactStore
    private let store: MealStore
    private let lines = LogLines()
    private let recorder: MealRecorder

    struct Refused: Error {}

    private var meals: URL { directory.appending(path: "meals", directoryHint: .isDirectory) }

    init() throws {
        storage = try Storage(directory: directory, schema: Schema.all)
        log = EventLog(storage: storage)
        artefacts = ArtefactStore(directory: directory)
        store = MealStore(storage: storage, log: log, foodDatabase: MealCapture.foodDatabase)
        recorder = MealRecorder(storage: storage, store: store, artefacts: artefacts, log: lines.log)
    }

    deinit {
        let meals = directory.appending(path: "meals", directoryHint: .isDirectory)
        for folder in (try? FileManager.default.contentsOfDirectory(atPath: meals.path)) ?? [] {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: meals.appending(path: folder).path)
        }
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // MARK: The record

    @Test func recordWritesOneMealEventWithTheEstimateCorrectionsRemoteRecordAndExtrasInOneTransaction() async throws {
        let draft = try await MealCapture.shared.value
        var changes = log.changes().makeAsyncIterator()

        try await recorder.recordMeal(draft) { [log] db in
            try log.insert(EventDraft(type: .intake, time: MealCapture.at, value: 30), in: db)
        }

        // One transaction is announced as one change.
        #expect(await changes.next()?.streams == [.meal, .intake])
        let event = try #require(try read { try self.log.event(draft.id, in: $0) })
        #expect(event.id == draft.input.attempt && event.type == .meal && event.time == draft.input.top.takenAt)
        #expect(try count("event") == 2)
        let meal = try #require(try await store.meal(draft.id))
        #expect(meal.estimate == MealCapture.stored(draft.estimate))
        #expect(meal.corrections == draft.corrections && meal.remote == draft.remote)
    }

    @Test func nothingAboutTheEstimateIsOnDiskBeforeRecord() async throws {
        let draft = try await MealCapture.draft()

        #expect(!FileManager.default.fileExists(atPath: meals.appending(path: draft.id.uuidString).path))
        #expect(artefacts.mealsWithFiles().isEmpty)
        #expect(try counts().values.allSatisfy { $0 == 0 })

        try await recorder.recordMeal(draft)

        #expect(artefacts.mealsWithFiles() == [draft.id])
        #expect(try count("event") == 1 && count("meal") == 1)
    }

    // MARK: The files

    @Test func theFilesAreThePhotoItsDepthAndTheMaskMeasuredFrom() async throws {
        let draft = try await MealCapture.shared.value
        try await recorder.recordMeal(draft)

        let names = artefacts.files(meal: draft.id).map(\.lastPathComponent).sorted()
        #expect(names == ["top.depth", "top.heic", "top.mask.png"])
        #expect(try data("top.heic", of: draft) == draft.input.top.photo)

        let depth = try #require(draft.input.top.depth)
        let file = try data("top.depth", of: draft)
        let count = depth.size.count
        #expect(file.count == 16 + count * 5)
        #expect(Self.uint32s(file, count: 4) == [UInt32(depth.size.width), UInt32(depth.size.height), 0, 0])
        let millimetres = Self.uint32s(file.dropFirst(16), count: count).map(Float.init(bitPattern:))
        #expect(millimetres.elementsEqual(depth.millimetres) { $0 == $1 || ($0.isNaN && $1.isNaN) })
        #expect(millimetres[0].isNaN)
        #expect(Array(file.suffix(count)) == depth.confidence && depth.confidence.prefix(2) == [0, 1])

        let mask = try #require(draft.estimate.topMask)
        let png = try #require(CGImageSourceCreateWithData(try data("top.mask.png", of: draft) as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(png, 0, nil))
        #expect(image.width == mask.size.width && image.height == mask.size.height)
        #expect(image.bitsPerComponent == 8 && image.bitsPerPixel == 8 && image.colorSpace?.model == .monochrome)
        let pixels = try #require(image.dataProvider?.data as Data?)
        let rows = (0..<image.height).map { Array(pixels[($0 * image.bytesPerRow)..<($0 * image.bytesPerRow + image.width)]) }
        #expect(Array(rows.joined()) == mask.classes)
        #expect(mask.classes.contains(UInt8(FoodList.keys.firstIndex(of: "white_rice")!)) && mask.classes.contains(UInt8(FoodList.background)))
    }

    @Test func thereIsNoDepthFileWhereThePhoneGaveNone() async throws {
        var draft = try await MealCapture.shared.value
        draft.input.top.depth = nil

        try await recorder.recordMeal(draft)

        #expect(artefacts.files(meal: draft.id).map(\.lastPathComponent).sorted() == ["top.heic", "top.mask.png"])
    }

    @Test func aFileThatCannotBeWrittenIsLoggedAndTheMealIsStillRecorded() async throws {
        let draft = try await MealCapture.shared.value
        let folder = meals.appending(path: draft.id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)

        try await recorder.recordMeal(draft)

        #expect(try await store.meal(draft.id) != nil)
        #expect(artefacts.files(meal: draft.id).isEmpty)
        let failed = lines.all.filter { $0.hasPrefix("event=artefact.failed") }
        #expect(failed == ["top.heic", "top.depth", "top.mask.png"].map { "event=artefact.failed id=\(draft.id.uuidString) code=\($0)" })
    }

    @Test func aTransactionThatThrowsRemovesTheFilesWrittenAndRethrows() async throws {
        let draft = try await MealCapture.shared.value

        await #expect(throws: Refused.self) {
            try await self.recorder.recordMeal(draft) { _ in throw Refused() }
        }

        #expect(artefacts.mealsWithFiles().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: meals.appending(path: draft.id.uuidString).path))
        #expect(try counts().values.allSatisfy { $0 == 0 })
    }

    // MARK: Deletion

    @Test func deletingTheMealsEventLeavesNoRowAndNoFileOfTheMeal() async throws {
        let draft = try await MealCapture.shared.value
        try await recorder.recordMeal(draft)
        let event = try #require(try read { try self.log.event(draft.id, in: $0) })
        #expect(!artefacts.files(meal: draft.id).isEmpty)
        let deletion = RecordDeletion(
            storage: storage, log: log, artefacts: artefacts,
            developerMode: DeveloperMode(defaults: try #require(UserDefaults(suiteName: suite))),
            exportDirectory: directory.appending(path: "tmp/export", directoryHint: .isDirectory)
        )

        try await deletion.delete(.rows(events: [event.seq], readings: []))
        await deletion.settled()

        #expect(try counts().values.allSatisfy { $0 == 0 })
        #expect(artefacts.files(meal: draft.id).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: meals.appending(path: draft.id.uuidString).path))
    }

    // MARK: Helpers

    private func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    private func count(_ table: String) throws -> Int {
        try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table)") ?? 0 }
    }

    /// The rows of `event` and of each of estimation's tables.
    private func counts() throws -> [String: Int] {
        try Dictionary(uniqueKeysWithValues: (["event"] + EstimationSchema.tables).map { ($0, try count($0)) })
    }

    private func data(_ name: String, of draft: MealDraft) throws -> Data {
        try Data(contentsOf: try #require(artefacts.url(meal: draft.id, name: name)))
    }

    /// `count` little-endian 32-bit words from the start of `data`.
    private static func uint32s(_ data: Data, count: Int) -> [UInt32] {
        let bytes = Array(data.prefix(count * 4))
        return (0..<count).map { word in
            (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[word * 4 + $1]) << (8 * $1) }
        }
    }
}
