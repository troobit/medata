import CryptoKit
import Foundation
import Platform
import Records
import Testing
@testable import Estimation
@testable import Training

/// `SpokenRequestStore` (voice 7.2; voice design, What is kept of a request).
@MainActor
final class SpokenRequestStoreTests {
    private let database: TrainingDatabase
    private let suite = "SpokenRequestStoreTests-\(UUID())"
    private let developerMode: DeveloperMode
    private let store: SpokenRequestStore
    private let time = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        database = try TrainingDatabase()
        developerMode = DeveloperMode(defaults: try #require(UserDefaults(suiteName: suite)))
        developerMode.isOn = true
        store = SpokenRequestStore(storage: database.storage, developerMode: developerMode, log: database.training)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private var folder: URL { database.directory.appending(path: "developer/spoken", directoryHint: .isDirectory) }

    private func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private func names(_ requests: [SpokenRequestRecord]) -> [String] {
        requests.map { "\($0.id.uuidString).json" }.sorted()
    }

    private func dose(_ record: RecordRef?, _ outcome: SpokenRequestRecord.Outcome = .recorded) -> SpokenRequestRecord {
        SpokenRequestRecord(
            at: time, route: .siri, request: "dose", received: ["units": .number(4), "kind": .string("bolus")],
            recorded: record.map { _ in .init(value: 4, kind: "bolus", time: time) }, line: record.map { _ in "4 units bolus, 08:00" },
            record: record, outcome: outcome, buildStamp: "abc1234-20261224-101500"
        )
    }

    private func event() throws -> RecordRef {
        let id = UUID()
        try database.insertEvent(id)
        return .event(id)
    }

    private func reading() throws -> RecordRef {
        let log = database.log
        return .reading(try #require(try database.write { try log.insert([ReadingDraft(time: time, value: 6.4, kind: "bgl", mark: "manual")], in: $0) }.first).seq)
    }

    // MARK: Keeping

    @Test func eachRequestIsAFileThatDecodesWithEveryMember() throws {
        var food = dose(try event())
        food.request = "food"
        food.matched = .init(food: "Muffin", source: "CoFID 2021", sourceKind: "table", grams: 160, isStated: true)
        var abandoned = dose(nil, .abandoned)
        abandoned.missing = "kind"
        let all = [food, dose(nil, .failed), abandoned]
        all.forEach(store.keep)

        #expect(files() == names(all))
        for request in all {
            #expect(try SpokenRequestRecord(json: Data(contentsOf: folder.appending(path: "\(request.id.uuidString).json"))) == request)
        }
        #expect(database.lines.all == [])
    }

    @Test func withDeveloperModeOffNothingIsWritten() {
        developerMode.isOn = false
        store.keep(dose(nil, .failed))
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func aFileThatCannotBeWrittenIsLogged() throws {
        try Data().write(to: folder)
        store.keep(dose(nil, .failed))
        #expect(database.errors.all == ["event=voice.keep_failed"])
    }

    // MARK: Undone and deleted

    /// The switch may have been turned off since (Q8).
    @Test(arguments: [true, false]) func anUndoneRequestStaysAndNamesNoRecord(isOn: Bool) throws {
        let (undone, other) = (dose(try event()), dose(try event()))
        [undone, other].forEach(store.keep)
        developerMode.isOn = isOn
        #expect(store.markUndone(try #require(undone.record)) == undone)

        var expected = undone
        (expected.outcome, expected.record) = (.undone, nil)
        #expect(store.requests().first { $0.id == undone.id } == expected)
        #expect(store.requests().first { $0.id == other.id } == other)

        store.putBack(undone)
        #expect(store.requests().first { $0.id == undone.id } == undone)
    }

    @Test func aRecordNoKeptRequestMadeIsNoneToMark() throws {
        store.keep(dose(nil, .failed))
        #expect(store.markUndone(try event()) == nil)
    }

    @Test func cleanUpRemovesTheRequestOfADeletedRecordAlone() throws {
        let (goneEvent, goneReading) = (dose(.event(UUID())), dose(.reading(99)))
        let kept = [dose(try event()), dose(try reading()), dose(nil, .undone), dose(nil, .failed), dose(nil, .abandoned)]
        (kept + [goneEvent, goneReading]).forEach(store.keep)
        store.cleanUp()
        #expect(files() == names(kept))
        #expect(database.lines.all == [])
    }

    @Test func withNothingKeptThereIsNothingToCleanUp() {
        store.cleanUp()
        #expect(files() == [] && database.lines.all == [])
    }

    // MARK: Counting, deleting and listing

    @Test func theFilesAreCountedListedAndDeleted() throws {
        #expect(store.kind == .spokenRequests && store.summary() == (0, 0))
        let all = [dose(try event()), dose(nil, .failed)]
        all.forEach(store.keep)
        let stored = try files().map { try Data(contentsOf: folder.appending(path: $0)) }
        let bytes = stored.map(\.count).reduce(0, +)
        #expect(store.summary() == (2, Int64(bytes)))

        let listed = try store.whole()
        #expect(Set(listed.map(\.id)) == Set(all.map(\.id)))
        let checksums = stored.map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
        #expect(Set(listed.map(\.sha256)) == Set(checksums))
        #expect(listed.map(\.bytes).reduce(0, +) == bytes)

        try store.deleteAll()
        #expect(files() == [] && store.summary() == (0, 0))
    }
}
