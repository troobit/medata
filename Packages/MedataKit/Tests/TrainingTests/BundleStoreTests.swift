import CryptoKit
import Foundation
import GRDB
import Platform
import Testing
@testable import Estimation
@testable import Training

/// `BundleStore`: a bundle is in `bundles/` complete, with its row, once, or not at all
/// (training 9.5, 11.4; training design, Bundles).
struct BundleStoreTests {
    private let database: TrainingDatabase
    private let store: BundleStore
    private let record = TestAttempt.record()

    init() throws {
        database = try TrainingDatabase()
        store = BundleStore(storage: database.storage, log: database.training)
    }

    private var id: UUID { record.input.attempt }

    private func folder(_ name: String) -> URL {
        database.directory.appending(path: "developer/\(name)", directoryHint: .isDirectory)
    }

    private func files(_ name: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder(name).path)) ?? []).sorted()
    }

    private func bundle(_ id: UUID) -> URL {
        folder("bundles").appending(path: "\(id.uuidString).medatabundle")
    }

    private func insertEntry(_ record: AttemptRecord) throws {
        try database.write { try database.entries.insert(EstimationLogEntry(attempt: record, remote: nil, bundle: .pending), in: $0) }
    }

    private func put(_ text: String, _ name: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appending(path: name))
    }

    // MARK: writing

    @Test func aWrittenBundleIsInPlaceWithItsRowAndItsLogRowSaysSo() async throws {
        try insertEntry(record)
        try await store.write(record)

        #expect(files("bundles") == ["\(id.uuidString).medatabundle"] && files("tmp") == [])
        #expect(try CaptureBundle(contentsOf: bundle(id)).input == record.input)
        let bytes = try Data(contentsOf: bundle(id))
        let row = try #require(try database.row("bundle"))
        #expect(row["attempt"] == id.uuidString && row["bytes"] == bytes.count)
        #expect(row["sha256"] == SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        #expect(abs(Date(milliseconds: row["written_at"]).timeIntervalSinceNow) < 60)
        #expect(try database.entries.entry(id)?.bundle == .written)
        #expect(try database.row("estimation_log")?["bundle"] == "written")
    }

    @Test func aSecondWriteForTheAttemptThrowsAndLeavesTheFirstAsItIs() async throws {
        try insertEntry(record)
        try await store.write(record)
        let (bytes, row) = (try Data(contentsOf: bundle(id)), try database.row("bundle"))

        let other = TestAttempt.record(id) { .refused(.noScale, partial: $0) }
        await #expect(throws: (any Error).self) { try await store.write(other) }

        #expect(try Data(contentsOf: bundle(id)) == bytes)
        #expect(try database.row("bundle") == row)
        #expect(files("tmp") == [])
        #expect(try database.entries.entry(id)?.bundle == .written)
    }

    /// Several at once for one attempt: one is kept, and it is whole.
    @Test func ofWritesMadeTogetherOneIsKept() async throws {
        try insertEntry(record)
        let written = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<4 {
                group.addTask { [store, record] in (try? await store.write(record)) != nil }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(written == 1)
        #expect(try database.count("bundle") == 1)
        #expect(try CaptureBundle(contentsOf: bundle(id)).input == record.input)
        #expect(files("bundles").count == 1 && files("tmp") == [])
    }

    /// The meal was deleted while its bundle was being written.
    @Test func whereTheAttemptsLogRowHasGoneNothingIsKept() async throws {
        try await store.write(record)
        #expect(files("bundles") == [] && files("tmp") == [])
        #expect(try database.count("bundle") == 0)
    }

    @Test func aFailedDatabaseWriteLeavesNoFileNoRowAndTheLogRowAsItWas() async throws {
        try insertEntry(record)
        try database.refuseInserts(into: "bundle")
        await #expect(throws: DatabaseError.self) { try await store.write(record) }
        #expect(files("bundles") == [] && files("tmp") == [])
        #expect(try database.count("bundle") == 0)
        #expect(try database.entries.entry(id)?.bundle == .pending)
    }

    /// The commit fails once the file is in place: the file goes too.
    @Test func aCommitThatFailsTakesTheFileBack() async throws {
        try insertEntry(record)
        let refusing = RefuseCommit(watching: bundle(id))
        database.storage.database.add(transactionObserver: refusing, extent: .databaseLifetime)
        await #expect(throws: RefuseCommit.Refused.self) { try await store.write(record) }
        #expect(refusing.sawTheFile)
        #expect(files("bundles") == [] && files("tmp") == [])
        #expect(try database.count("bundle") == 0)
        #expect(try database.entries.entry(id)?.bundle == .pending)
    }

    /// A file with no row, which a crash before the commit leaves, is not replaced by a write.
    @Test func aFileThatIsThereIsNotReplaced() async throws {
        try insertEntry(record)
        try put("earlier", "\(id.uuidString).medatabundle", in: folder("bundles"))
        await #expect(throws: (any Error).self) { try await store.write(record) }
        #expect(try Data(contentsOf: bundle(id)) == Data("earlier".utf8))
        #expect(try database.count("bundle") == 0 && files("tmp") == [])
    }

    // MARK: kept inputs

    /// 9.4, 9.5: with the meal's bundle, whether that is written or not.
    @Test func deletingAMealTakesItsKeptInputAndDeletingAllTakesEveryOne() throws {
        let inputs = KeptInputs(storage: database.storage, log: database.training)
        let others = [TestAttempt.record(), TestAttempt.record()]
        for record in [record] + others {
            try inputs.keep(record.input, context: record.context)
            try inputs.mark("ended", attempt: record.input.attempt)
        }
        try store.delete(meal: id)
        #expect(Set(inputs.attempts()) == Set(others.map(\.input.attempt)))
        try store.deleteAll()
        #expect(files("inputs") == [])
    }

    // MARK: launch

    @Test func atLaunchTmpIsEmptiedAndAFileWithNoRowIsRemoved() async throws {
        let meal = TestAttempt.record()
        try insertEntry(record)
        try database.insertEvent(meal.input.attempt)
        try insertEntry(meal)
        try await store.write(record)
        try await store.write(meal)
        try put("partial", UUID().uuidString, in: folder("tmp"))
        try put("no row", "\(UUID().uuidString).medatabundle", in: folder("bundles"))
        // The deleted meal's row goes by the cascade, and its file here.
        try database.deleteEvent(meal.input.attempt)
        let bytes = try Data(contentsOf: bundle(id))

        store.cleanUp()

        #expect(files("tmp") == [] && files("bundles") == ["\(id.uuidString).medatabundle"])
        #expect(try Data(contentsOf: bundle(id)) == bytes)
        #expect(database.errors.all.isEmpty)
    }

    /// The app ended before the bundle was written.
    @Test func atLaunchABundleStillPendingIsFailedAndEveryOtherStateStays() async throws {
        let others = [BundleState.written, .off, .skipped, .failed].map { (TestAttempt.record(), $0) }
        try insertEntry(record)
        try database.write { db in
            for (other, state) in others {
                try database.entries.insert(EstimationLogEntry(attempt: other, remote: nil, bundle: state), in: db)
            }
        }
        store.cleanUp()
        #expect(try database.entries.entry(id)?.bundle == .failed)
        #expect(try database.read { try String.fetchOne($0, sql: "SELECT bundle FROM estimation_log WHERE attempt = ?", arguments: [id.uuidString]) } == "failed")
        for (other, state) in others {
            #expect(try database.entries.entry(other.input.attempt)?.bundle == state)
        }
    }

    @Test func aFirstLaunchHasNothingToCleanUp() {
        store.cleanUp()
        #expect(database.lines.all.isEmpty)
    }

    /// Without the rows, no file can be called one that has none.
    @Test func whereTheRowsCannotBeReadNoBundleIsRemoved() async throws {
        try insertEntry(record)
        try await store.write(record)
        try database.storage.database.close()
        store.cleanUp()
        #expect(files("bundles").count == 1)
        #expect(database.errors.all == ["event=bundle.cleanup_failed"])
    }
}

/// Refuses the first commit made after the file watched for is in place.
private final class RefuseCommit: TransactionObserver, @unchecked Sendable {
    struct Refused: Error {}

    private let file: URL
    private(set) var sawTheFile = false

    init(watching file: URL) {
        self.file = file
    }

    func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool { true }
    func databaseDidChange(with event: DatabaseEvent) {}

    func databaseWillCommit() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        sawTheFile = true
        throw Refused()
    }

    func databaseDidCommit(_ db: Database) {}
    func databaseDidRollback(_ db: Database) {}
}
