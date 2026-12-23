import CryptoKit
import Foundation
import Platform
import Testing
@testable import Estimation
@testable import Training

/// `Inbox`: a finished pull takes from the phone the bundles it lists and has checked, and nothing
/// else (training 15.9; training design, Outbox and inbox).
struct InboxTests {
    private let database: TrainingDatabase
    private let bundles: BundleStore
    private let inbox: Inbox

    init() throws {
        database = try TrainingDatabase()
        bundles = BundleStore(storage: database.storage, log: database.training)
        inbox = Inbox(storage: database.storage, bundles: bundles, log: database.training)
        try FileManager.default.createDirectory(at: folder("inbox"), withIntermediateDirectories: true)
    }

    private func folder(_ name: String) -> URL {
        database.directory.appending(path: "developer/\(name)", directoryHint: .isDirectory)
    }

    private func files(_ name: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder(name).path)) ?? []).sorted()
    }

    /// An attempt with its log row and its bundle, as a pull lists it.
    private func bundle() async throws -> PullManifest.Bundle {
        let record = TestAttempt.record()
        let id = record.input.attempt
        try database.write { try database.entries.insert(EstimationLogEntry(attempt: record, remote: nil, bundle: .pending), in: $0) }
        try await bundles.write(record)
        let data = try Data(contentsOf: folder("bundles").appending(path: "\(id.uuidString).medatabundle"))
        return PullManifest.Bundle(attempt: id, bytes: data.count, sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    private func put(_ pulled: [PullManifest.Bundle], id: String = "p1", isReady: Bool = true) throws {
        try PulledBundles(bundles: pulled).encoded().write(to: folder("inbox").appending(path: "pulled-\(id).json"))
        if isReady { try Data().write(to: folder("inbox").appending(path: "pulled-\(id).ready")) }
    }

    private func rows() throws -> Set<String> {
        try database.read { try String.fetchSet($0, sql: "SELECT attempt FROM bundle") }
    }

    @Test func aListedBundleWithItsChecksumGoesWithItsRowAndNothingElse() async throws {
        let (pulled, kept) = (try await bundle(), try await bundle())
        try put([pulled])
        try Data("another".utf8).write(to: folder("inbox").appending(path: "other.json"))

        await inbox.process()

        #expect(files("bundles") == ["\(kept.attempt.uuidString).medatabundle"])
        #expect(try rows() == [kept.attempt.uuidString])
        #expect(files("inbox") == ["other.json"])
        // Its entry still says that a bundle was written.
        #expect(try database.entries.entry(pulled.attempt)?.bundle == .written)
        #expect(try database.count("estimation_log") == 2)
        #expect(database.errors.all == [])
    }

    @Test func aListWithNoReadyFileDeletesNothing() async throws {
        let bundle = try await bundle()
        try put([bundle], isReady: false)
        await inbox.process()
        #expect(files("bundles").count == 1 && files("inbox") == ["pulled-p1.json"])
        #expect(try rows() == [bundle.attempt.uuidString])
    }

    @Test func aBundleWithAnotherChecksumOrNoneHereIsLeftAndTheListIsDone() async throws {
        var changed = try await bundle()
        let right = try await bundle()
        changed.sha256 = String(repeating: "0", count: 64)
        try put([changed, PullManifest.Bundle(attempt: UUID(), bytes: 1, sha256: right.sha256), right])
        await inbox.process()
        #expect(files("bundles") == ["\(changed.attempt.uuidString).medatabundle"])
        #expect(try rows() == [changed.attempt.uuidString])
        #expect(files("inbox") == [])
    }

    @Test func eachFinishedPullIsDone() async throws {
        let (first, second, third) = (try await bundle(), try await bundle(), try await bundle())
        try put([first], id: "p1")
        try put([second], id: "p2", isReady: false)
        try put([third], id: "p3")
        await inbox.process()
        #expect(try rows() == [second.attempt.uuidString])
        #expect(files("inbox") == ["pulled-p2.json"])
    }

    /// It is tried again the next time.
    @Test func aListThatCannotBeReadStaysAndDeletesNothing() async throws {
        _ = try await bundle()
        try put([])
        try Data("{".utf8).write(to: folder("inbox").appending(path: "pulled-p1.json"))
        await inbox.process()
        #expect(files("bundles").count == 1 && files("inbox") == ["pulled-p1.json", "pulled-p1.ready"])
        #expect(database.errors.all.count == 1 && database.errors.all.first?.hasPrefix("event=inbox.failed code=") == true)
    }

    @Test func withNoInboxThereIsNothingToDo() async throws {
        try FileManager.default.removeItem(at: folder("inbox"))
        await inbox.process()
        #expect(database.errors.all == [])
    }
}
