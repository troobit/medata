import Foundation
import GRDB
import Platform
import Records
import Testing
@testable import Estimation
@testable import MedataKit
@testable import Training

/// The four stores behind what developer mode collects: their counts, `Delete collected data`, and
/// the deletion of a meal (training 9.1, 9.3 to 9.5).
@MainActor
final class CollectedKindTests {
    private let database: TrainingDatabase
    private let suite = "CollectedKindTests-\(UUID())"
    private let defaults: UserDefaults
    private let developerMode: DeveloperMode
    private let notes: NoteStore
    private let bundles: BundleStore
    private let spoken: SpokenRequestStore
    private let artefacts: ArtefactStore
    private let deletion: RecordDeletion

    private var stores: [any CollectedKindStore] { [notes, database.entries, bundles, database.weighed, spoken] }

    init() throws {
        database = try TrainingDatabase()
        defaults = try #require(UserDefaults(suiteName: suite))
        developerMode = DeveloperMode(defaults: defaults)
        notes = NoteStore(storage: database.storage, log: database.training)
        bundles = BundleStore(storage: database.storage, log: database.training)
        spoken = SpokenRequestStore(storage: database.storage, developerMode: developerMode.reader, log: database.training)
        artefacts = ArtefactStore(directory: database.directory)
        deletion = RecordDeletion(
            storage: database.storage, log: database.log, artefacts: artefacts, developerMode: developerMode,
            exportDirectory: database.directory.appending(path: "export", directoryHint: .isDirectory)
        )
        stores.forEach(developerMode.register)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func files(_ name: String) -> [URL] {
        let folder = database.directory.appending(path: "developer/\(name)", directoryHint: .isDirectory)
        return (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    private func bytes(_ files: [URL]) throws -> Int64 {
        try files.reduce(0) { try $0 + Int64(Data(contentsOf: $1).count) }
    }

    /// A recorded meal with a log entry, a bundle, a weighed record and a linked note with a screenshot.
    @discardableResult
    private func meal() async throws -> UUID {
        let record = TestAttempt.record()
        let id = record.input.attempt
        let weighed = WeighedRecord(meal: id, enteredAt: TestAttempt.takenAt, weights: [("white_rice", 150)], database: TestFoods.database)
        _ = try await database.recorder.recordMeal(TestAttempt.draft(id), extras: MealExtras(storage: database.storage).writing(
            attempt: id, entry: EstimationLogEntry(attempt: record, remote: nil, bundle: .pending), weighed: weighed
        ))
        try await bundles.write(record)
        try save(Note.Link(attempt: id, displayed: nil))
        return id
    }

    /// An attempt never recorded, with a log entry, a bundle and a linked note.
    @discardableResult
    private func attempt() async throws -> UUID {
        let record = TestAttempt.record { .refused(.noScale, partial: $0) }
        try database.write { try database.entries.insert(EstimationLogEntry(attempt: record, remote: nil, bundle: .pending), in: $0) }
        try await bundles.write(record)
        try save(Note.Link(attempt: record.input.attempt, displayed: nil))
        return record.input.attempt
    }

    private func save(_ link: Note.Link?) throws {
        try notes.save(
            Note(createdAt: TestAttempt.takenAt, screen: "MealDetail", text: "é", buildStamp: "stamp", link: link), screenshot: Data("a png".utf8)
        )
    }

    // MARK: the counts

    @Test func withNothingCollectedEachCountAndSizeIsZero() {
        for store in stores {
            #expect(store.summary() == (0, 0), "\(store.kind)")
        }
        #expect(Set(stores.map(\.kind)) == Set(CollectedKind.allCases))
        #expect(developerMode.collectedBytes() == 0)
    }

    @Test func eachKindGivesItsCountAndItsSize() async throws {
        try await meal()
        try await attempt()
        try save(nil)

        let entries = try database.read { try String.fetchAll($0, sql: "SELECT entry FROM estimation_log") }
        #expect(database.entries.summary() == (2, Int64(entries.map(\.utf8.count).reduce(0, +))))
        let foods = try database.read { try String.fetchAll($0, sql: "SELECT foods FROM weighed_record") }
        #expect(database.weighed.summary() == (1, Int64(foods.map(\.utf8.count).reduce(0, +))))
        #expect(files("bundles").count == 2)
        #expect(bundles.summary() == (2, try bytes(files("bundles"))))
        #expect(files("notes").count == 6)
        #expect(notes.summary() == (3, try bytes(files("notes"))))
        #expect(developerMode.collectedBytes() == stores.map { $0.summary().bytes }.reduce(0, +))
        #expect(developerMode.collectedBytes() > 0)
    }

    // MARK: Delete collected data

    @Test func deletingWhatWasCollectedEmptiesTheFourKindsAndNothingElse() async throws {
        let meal = try await meal()
        try await attempt()
        try save(nil)
        let presets = Presets(defaults: defaults)
        try presets.save(Preset(name: "Toast", carbs: 30))
        developerMode.isOn = true
        spoken.keep(SpokenRequestRecord(at: TestAttempt.takenAt, route: .siri, request: "dose", received: [:], outcome: .failed))
        #expect(spoken.summary().count == 1 && files("spoken").count == 1)
        defaults.set(false, forKey: AttemptRecorder.captureBundlesKey)
        let artefactsBefore = artefacts.mealsWithFiles()
        let (presetsBefore, foodsBefore) = (presets.all(), try database.count("meal_food"))
        #expect(!artefactsBefore.isEmpty && foodsBefore > 0)

        try developerMode.deleteCollected()

        for store in stores {
            #expect(store.summary() == (0, 0), "\(store.kind)")
        }
        #expect(files("notes") == [] && files("bundles") == [] && files("spoken") == [])
        #expect(try database.count("event") == 1 && database.count("meal_food") == foodsBefore)
        #expect(artefacts.mealsWithFiles() == artefactsBefore && artefactsBefore.contains(meal))
        #expect(presets.all() == presetsBefore)
        #expect(developerMode.isOn && defaults.object(forKey: AttemptRecorder.captureBundlesKey) as? Bool == false)
    }

    /// A bundle whose write was under way when its log row was deleted is not kept.
    @Test func aBundleWrittenAfterTheDeletionIsNotKept() async throws {
        let record = TestAttempt.record()
        try database.write { try database.entries.insert(EstimationLogEntry(attempt: record, remote: nil, bundle: .pending), in: $0) }
        try developerMode.deleteCollected()
        try await bundles.write(record)
        #expect(files("bundles") == [] && bundles.summary() == (0, 0))
    }

    // MARK: deleting a meal

    @Test func deletingAMealTakesWhatWasCollectedOfItAndLeavesTheRest() async throws {
        let (gone, kept) = (try await meal(), try await meal())
        let unrecorded = try await attempt()
        try save(nil)
        try save(Note.Link(refusal: .reason(.tooTilted)))

        let seq = try database.read { try Int64.fetchOne($0, sql: "SELECT seq FROM event WHERE id = ?", arguments: [gone.uuidString]) }
        try await deletion.delete(.rows(events: [try #require(seq)], readings: []))
        await deletion.settled()

        #expect(try database.entries.entry(gone) == nil && database.weighed.record(meal: gone) == nil)
        #expect(try database.entries.entry(kept) != nil && database.weighed.record(meal: kept) != nil && database.entries.entry(unrecorded) != nil)
        #expect(Set(files("bundles").map { $0.deletingPathExtension().lastPathComponent }) == [kept.uuidString, unrecorded.uuidString])
        #expect(try database.count("bundle") == 2)
        let links = try notes.notes().map(\.link)
        #expect(Set(links.compactMap { $0?.attempt }) == [kept, unrecorded])
        #expect(links.count == 4 && files("notes").count == 8)
    }
}
