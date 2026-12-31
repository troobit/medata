import CryptoKit
import Foundation
import Platform
import Records
import Synchronization
import Testing
@testable import Training

/// `SpokenRequestRecord` and `SpokenRequestStore` (voice 7.2; voice design, What is kept of a request).
struct SpokenRequestStoreTests {
    private let database: TrainingDatabase
    private let store: SpokenRequestStore
    private let isOn = Switch()
    private let at = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        database = try TrainingDatabase()
        store = SpokenRequestStore(storage: database.storage, developerMode: { [isOn] in isOn.value.withLock { $0 } }, log: database.training)
    }

    private var folder: URL { database.directory.appending(path: "developer/spoken", directoryHint: .isDirectory) }

    private func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private func file(_ record: SpokenRequestRecord) -> URL {
        folder.appending(path: "\(record.id.uuidString).json")
    }

    private func read(_ record: SpokenRequestRecord) throws -> SpokenRequestRecord {
        try SpokenRequestRecord(json: Data(contentsOf: file(record)))
    }

    /// A dose Siri brought, recorded as the event or reading given.
    private func recorded(_ ref: RecordRef) -> SpokenRequestRecord {
        SpokenRequestRecord(
            at: at, route: .siri, request: "dose", received: ["units": .number(4), "kind": .string("bolus")],
            recorded: .init(value: 4, kind: "bolus", time: at), line: "4 units bolus, 08:00", record: ref, outcome: .recorded,
            buildStamp: "abc1234-20261224-101500"
        )
    }

    private func unrecorded(_ outcome: SpokenRequestRecord.Outcome, missing: String? = nil) -> SpokenRequestRecord {
        SpokenRequestRecord(
            at: at, route: .dictation, request: "food", received: ["text": .string("a zzzz")], missing: missing, outcome: outcome,
            buildStamp: "abc1234-20261224-101500"
        )
    }

    /// A stored event with a kept request that names it.
    private func keptEvent() throws -> (UUID, SpokenRequestRecord) {
        let id = UUID()
        try database.insertEvent(id)
        let record = recorded(.event(id))
        store.keep(record)
        return (id, record)
    }

    private func insertReading() throws -> Int64 {
        try database.write { try database.log.insert([ReadingDraft(time: at, value: 6.4, kind: "bgl", mark: "manual")], in: $0)[0].seq }
    }

    // MARK: keeping

    @Test func nothingIsWrittenWithDeveloperModeOff() {
        isOn.value.withLock { $0 = false }
        store.keep(recorded(.event(UUID())))
        store.keep(unrecorded(.failed))
        #expect(files() == [] && store.summary() == (0, 0))
        #expect(database.lines.all == [])
    }

    @Test func eachOfRecordedFailedAndAbandonedIsOneFile() throws {
        let food = SpokenRequestRecord.Matched(food: "Muffin", source: "CoFID 2021", sourceKind: "table", grams: 160, amountSaid: true)
        var muffin = recorded(.reading(7))
        (muffin.request, muffin.matched) = ("food", food)
        let (failed, abandoned) = (unrecorded(.failed), unrecorded(.abandoned, missing: "carbohydrate"))
        for record in [muffin, failed, abandoned] { store.keep(record) }

        #expect(files() == [muffin, failed, abandoned].map { "\($0.id.uuidString).json" }.sorted())
        #expect(try read(muffin) == muffin && read(failed) == failed && read(abandoned) == abandoned)
        #expect(try read(muffin).matched == food && read(muffin).record == .reading(7))
        #expect(try read(abandoned).missing == "carbohydrate" && read(abandoned).record == nil && read(abandoned).recorded == nil)
    }

    /// The names the Mac's tool reads.
    @Test func theFileIsTheJSONOfTheDesign() throws {
        let (id, record) = try keptEvent()
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file(record))) as? [String: Any])
        #expect(Set(object.keys) == ["id", "at", "route", "request", "received", "recorded", "line", "record", "outcome", "buildStamp"])
        #expect(object["at"] as? String == "2027-01-15T08:00:00Z" && object["route"] as? String == "siri")
        #expect(object["outcome"] as? String == "recorded" && object["request"] as? String == "dose")
        let received = try #require(object["received"] as? [String: Any])
        #expect(received["units"] as? Int == 4 && received["kind"] as? String == "bolus")
        let stored = try #require(object["recorded"] as? [String: Any])
        #expect(stored["value"] as? Double == 4 && stored["kind"] as? String == "bolus" && stored["time"] as? String == "2027-01-15T08:00:00Z")
        #expect(try String(contentsOf: file(record), encoding: .utf8).contains(id.uuidString))
    }

    @Test func aRequestThatCannotBeKeptIsLoggedAndNothingThrows() throws {
        try Data().write(to: folder)
        store.keep(unrecorded(.failed))
        #expect(database.lines.all.count == 1 && database.lines.all[0].contains("voice.keep_failed"))
    }

    // MARK: undone

    @Test func markingUndoneKeepsTheFileSetsTheOutcomeAndClearsTheRecord() throws {
        let (id, record) = try keptEvent()
        let other = recorded(.event(UUID()))
        store.keep(other)

        #expect(store.markUndone(.event(id)) == [record])

        var undone = record
        (undone.outcome, undone.record) = (.undone, nil)
        #expect(try read(record) == undone && read(other) == other)
        #expect(files().count == 2)
    }

    @Test func markingUndoneReachesARequestKeptBeforeTheSwitchWentOff() throws {
        let (id, record) = try keptEvent()
        isOn.value.withLock { $0 = false }
        #expect(store.markUndone(.event(id)) == [record])
        #expect(try read(record).outcome == .undone)
        // As after a deletion that threw.
        store.putBack([record])
        #expect(try read(record) == record)
    }

    // MARK: cleaning up

    @Test func cleanUpRemovesTheRequestOfADeletedRecordAndKeepsTheRest() throws {
        let (gone, ofGone) = try keptEvent()
        let (_, ofKept) = try keptEvent()
        let (undone, ofUndone) = try keptEvent()
        let seq = try insertReading()
        let (ofReading, ofNoReading) = (recorded(.reading(seq)), recorded(.reading(seq + 1)))
        let (failed, abandoned) = (unrecorded(.failed), unrecorded(.abandoned))
        for record in [ofReading, ofNoReading, failed, abandoned] { store.keep(record) }
        try Data("partial".utf8).write(to: folder.appending(path: ".dat.nosync1234"))

        store.markUndone(.event(undone))
        try database.deleteEvent(gone)
        try database.deleteEvent(undone)
        isOn.value.withLock { $0 = false }
        store.cleanUp()

        #expect(files() == [ofKept, ofUndone, ofReading, failed, abandoned].map { "\($0.id.uuidString).json" }.sorted())
        #expect(!files().contains("\(ofGone.id.uuidString).json") && !files().contains("\(ofNoReading.id.uuidString).json"))
        #expect(database.lines.all == [])
    }

    @Test func cleanUpWithNothingKeptDoesNothing() {
        store.cleanUp()
        #expect(files() == [] && database.lines.all == [])
    }

    // MARK: what developer mode counts and deletes

    @Test func theSummaryCountsAndSizesAndDeletingAllEmptiesIt() throws {
        #expect(store.kind == .spokenRequests && store.summary() == (0, 0))
        let records = [recorded(.reading(1)), unrecorded(.failed), unrecorded(.abandoned)]
        for record in records { store.keep(record) }
        let bytes = try records.reduce(0) { try $0 + Int64(Data(contentsOf: file($1)).count) }
        #expect(store.summary() == (3, bytes) && store.collectedBytes() == bytes && bytes > 0)

        // A request is of no meal.
        try store.delete(meal: UUID())
        #expect(store.summary().count == 3)

        try store.deleteAll()
        #expect(files() == [] && store.summary() == (0, 0))
    }

    // MARK: for a pull

    @Test func theWholeListGivesEachFileWithItsSizeAndChecksum() throws {
        #expect(store.whole() == [])
        let records = [recorded(.reading(1)), unrecorded(.failed)]
        for record in records { store.keep(record) }
        try Data("not a request".utf8).write(to: folder.appending(path: "\(UUID().uuidString).json"))

        let listed = store.whole()
        #expect(Set(listed.map(\.id)) == Set(records.map(\.id)) && listed.count == 2)
        for record in records {
            let bytes = try Data(contentsOf: file(record))
            let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            #expect(listed.first { $0.id == record.id } == PullManifest.Spoken(id: record.id, bytes: bytes.count, sha256: hash))
        }
    }

    @Test func aManifestEncodesAndDecodesWithItsKeptRequestsAndOneWithoutThemStillDecodes() throws {
        var manifest = PullManifest(publishedAt: at, developerMode: true, buildStamp: "abc1234-20261224-101500")
        manifest.spoken = [PullManifest.Spoken(id: UUID(), bytes: 12, sha256: "ab")]
        #expect(try PullManifest(json: manifest.encoded()) == manifest)

        var object = try #require(try JSONSerialization.jsonObject(with: manifest.encoded()) as? [String: Any])
        #expect((object["spoken"] as? [[String: Any]])?.first?["bytes"] as? Int == 12)
        object["spoken"] = nil
        let without = try PullManifest(json: JSONSerialization.data(withJSONObject: object))
        #expect(without.spoken == nil && without.id == manifest.id && without.notes == [])
    }
}

/// The developer mode switch, as the test sets it.
private final class Switch: Sendable {
    let value = Mutex(true)
}
