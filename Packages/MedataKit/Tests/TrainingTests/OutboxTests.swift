import CryptoKit
import Foundation
import GRDB
import Platform
import Records
import Testing
@testable import Estimation
@testable import MedataKit
@testable import Training

/// `Outbox` and `PullManifest`: what a pull may copy is listed whole, with the snapshot it belongs
/// to, or not at all (training 15.1, 15.2; training design, Outbox and inbox).
@MainActor
final class OutboxTests {
    private let database: TrainingDatabase
    private let suite = "OutboxTests-\(UUID())"
    private let developerMode: DeveloperMode
    private let notes: NoteStore
    private let spoken: SpokenRequestStore
    private let bundles: BundleStore
    private let outbox: Outbox

    init() throws {
        database = try TrainingDatabase()
        developerMode = DeveloperMode(defaults: try #require(UserDefaults(suiteName: suite)))
        developerMode.isOn = true
        notes = NoteStore(storage: database.storage, log: database.training)
        bundles = BundleStore(storage: database.storage, log: database.training)
        spoken = SpokenRequestStore(storage: database.storage, developerMode: developerMode, log: database.training)
        outbox = Outbox(
            storage: database.storage, notes: notes, spoken: spoken, developerMode: developerMode, buildStamp: "abc1234-20261224-101500", log: database.training
        )
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func folder(_ name: String) -> URL {
        database.directory.appending(path: "developer/\(name)", directoryHint: .isDirectory)
    }

    private func files(_ name: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder(name).path)) ?? []).sorted()
    }

    private var snapshot: URL { folder("outbox").appending(path: "medata.sqlite") }

    private func manifest() throws -> PullManifest {
        try PullManifest(json: Data(contentsOf: folder("outbox").appending(path: "manifest.json")))
    }

    private func listed(_ file: URL) throws -> PullManifest.File {
        let bytes = try Data(contentsOf: file)
        return PullManifest.File(bytes: bytes.count, sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
    }

    /// An attempt with its log row, and its bundle where it is to have one.
    @discardableResult
    private func attempt(hasBundle: Bool = true) async throws -> UUID {
        let record = TestAttempt.record()
        try database.write { try database.entries.insert(EstimationLogEntry(attempt: record, remote: nil, bundle: .pending), in: $0) }
        if hasBundle { try await bundles.write(record) }
        return record.input.attempt
    }

    private func note(screenshot: Data?) throws -> Note {
        let note = Note(createdAt: TestAttempt.takenAt, screen: "Home", text: "é", buildStamp: "stamp")
        try notes.save(note, screenshot: screenshot)
        return note
    }

    // MARK: with developer mode on

    /// 11.8: a kept input is no bundle yet.
    @Test func aKeptInputIsInNoManifest() async throws {
        let record = TestAttempt.record()
        try KeptInputs(storage: database.storage, log: database.training).keep(record.input, context: record.context)
        let written = try await attempt()
        await outbox.publish()
        #expect(try manifest().bundles.map(\.attempt) == [written])
        #expect(try !Data(contentsOf: folder("outbox").appending(path: "manifest.json")).contains(Data(record.input.attempt.uuidString.utf8)))
    }

    @Test func theManifestListsTheSnapshotTheWholeNotesAndTheBundlesWithRows() async throws {
        let (first, second) = (try await attempt(), try await attempt())
        try await attempt(hasBundle: false)
        let (pictured, bare) = (try note(screenshot: Data("a png".utf8)), try note(screenshot: nil))
        // None of these is whole: a screenshot alone, a note that names one that is not there, a file
        // that is no note, and a bundle with no row.
        try Data("a png".utf8).write(to: folder("notes").appending(path: "\(UUID().uuidString).png"))
        let broken = try note(screenshot: Data("a png".utf8))
        try FileManager.default.removeItem(at: folder("notes").appending(path: "\(broken.id.uuidString).png"))
        try Data("{".utf8).write(to: folder("notes").appending(path: "\(UUID().uuidString).json"))
        try Data("a bundle".utf8).write(to: folder("bundles").appending(path: "\(UUID().uuidString).medatabundle"))

        await outbox.publish()

        #expect(FileManager.default.fileExists(atPath: folder("inbox").path), "a pull has where to leave its list")
        let manifest = try manifest()
        #expect(manifest.format == 1 && manifest.developerMode && manifest.buildStamp == "abc1234-20261224-101500")
        #expect(abs(manifest.publishedAt.timeIntervalSinceNow) < 60)
        #expect(manifest.databaseID?.uuidString == (try database.row("training_meta")?["database_id"]))
        #expect(try manifest.snapshot == listed(snapshot))
        func file(_ note: Note, _ type: String) throws -> PullManifest.File {
            try listed(folder("notes").appending(path: "\(note.id.uuidString).\(type)"))
        }
        #expect(Set(manifest.notes.map(\.id)) == [pictured.id, bare.id] && manifest.notes.count == 2)
        #expect(try manifest.notes.first { $0.id == pictured.id } == .init(id: pictured.id, json: file(pictured, "json"), screenshot: file(pictured, "png")))
        #expect(try manifest.notes.first { $0.id == bare.id } == .init(id: bare.id, json: file(bare, "json"), screenshot: nil))
        #expect(Set(manifest.bundles.map(\.attempt)) == [first, second] && manifest.bundles.count == 2)
        for bundle in manifest.bundles {
            let file = try listed(folder("bundles").appending(path: "\(bundle.attempt.uuidString).medatabundle"))
            #expect(bundle.bytes == file.bytes && bundle.sha256 == file.sha256)
        }
        #expect(files("tmp") == [])
        #expect(database.errors.all == [])
    }

    /// A manifest that says nothing of spoken requests is read all the same.
    @Test func theSpokenRequestsAreListedWithTheirChecksums() async throws {
        let request = SpokenRequestRecord(at: TestAttempt.takenAt, route: .siri, request: "dose", received: [:], outcome: .abandoned)
        spoken.keep(request)
        try Data("{".utf8).write(to: folder("spoken").appending(path: "\(UUID().uuidString).json"))
        await outbox.publish()
        let file = try listed(folder("spoken").appending(path: "\(request.id.uuidString).json"))
        #expect(try manifest().spoken == [PullManifest.Spoken(id: request.id, bytes: file.bytes, sha256: file.sha256)])

        var without = try manifest()
        without.spoken = nil
        let json = try without.encoded()
        #expect(!String(decoding: json, as: UTF8.self).contains("spoken"))
        #expect(try PullManifest(json: json) == without)
    }

    /// The names the Mac's tool reads (training design, Pull manifest).
    @Test func theManifestIsTheJSONOfTheDesign() async throws {
        try await attempt()
        _ = try note(screenshot: Data("a png".utf8))
        await outbox.publish()
        let data = try Data(contentsOf: folder("outbox").appending(path: "manifest.json"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["format", "id", "publishedAt", "developerMode", "buildStamp", "databaseID", "snapshot", "notes", "bundles", "spoken"])
        #expect((object["publishedAt"] as? String)?.wholeMatch(of: /\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ/) != nil)
        let note = try #require((object["notes"] as? [[String: Any]])?.first)
        #expect(Set(note.keys) == ["id", "json", "screenshot"] && Set((note["json"] as? [String: Any] ?? [:]).keys) == ["bytes", "sha256"])
        #expect(Set((object["bundles"] as? [[String: Any]])?.first?.keys.map { $0 } ?? []) == ["attempt", "bytes", "sha256"])
    }

    /// One file, with the rows still in the write-ahead log when it was taken, that opens read-only.
    @Test func theSnapshotIsAWholeDatabaseInOneFile() async throws {
        let id = try await attempt()
        await outbox.publish()
        #expect(files("outbox") == ["manifest.json", "medata.sqlite"])

        #expect(try strings("PRAGMA integrity_check") == ["ok"])
        #expect(try strings("PRAGMA journal_mode") == ["delete"])
        #expect(try strings("SELECT attempt FROM estimation_log") == [id.uuidString])
        #expect(files("outbox") == ["manifest.json", "medata.sqlite"])
    }

    /// The first column of the snapshot's rows, read through a connection that cannot write.
    private func strings(_ sql: String) throws -> [String] {
        var configuration = Configuration()
        configuration.readonly = true
        let copy = try DatabaseQueue(path: snapshot.path, configuration: configuration)
        defer { try? copy.close() }
        return try copy.read { try String.fetchAll($0, sql: sql) }
    }

    /// A rename moves a file's change time on, so the later of the two was put in place last.
    @Test func theSnapshotIsInPlaceBeforeTheManifestThatNamesIt() async throws {
        await outbox.publish()
        #expect(try changed(snapshot) < changed(folder("outbox").appending(path: "manifest.json")))
    }

    private func changed(_ file: URL) throws -> Int {
        var status = stat()
        try #require(stat(file.path, &status) == 0)
        return status.st_ctimespec.tv_sec * 1_000_000_000 + status.st_ctimespec.tv_nsec
    }

    @Test func eachPublishTakesTheEarlierOnesPlace() async throws {
        await outbox.publish()
        let earlier = try manifest()
        let id = try await attempt()
        await outbox.publish()
        #expect(try manifest().id != earlier.id && manifest().bundles.map(\.attempt) == [id])
        #expect(try manifest().databaseID == earlier.databaseID && manifest().snapshot == listed(snapshot))
        #expect(files("outbox") == ["manifest.json", "medata.sqlite"] && files("tmp") == [])
    }

    // MARK: with it off

    @Test func withDeveloperModeOffTheManifestSaysSoAndThereIsNoSnapshot() async throws {
        try await attempt()
        _ = try note(screenshot: nil)
        await outbox.publish()
        developerMode.isOn = false
        await outbox.publish()
        let manifest = try manifest()
        #expect(!manifest.developerMode && manifest.snapshot == nil && manifest.notes == [] && manifest.bundles == [])
        #expect(files("outbox") == ["manifest.json"])
        #expect(database.errors.all == [])
    }

    // MARK: failures

    /// Each a publish over an earlier one, which goes too.
    @Test(arguments: ["no temporary folder", "no place for the snapshot", "no place for the manifest", "cancelled"])
    func aPublishThatFailsLeavesNeither(_ cause: String) async throws {
        await outbox.publish()
        #expect(files("outbox") == ["manifest.json", "medata.sqlite"])
        switch cause {
        case "no temporary folder":
            try FileManager.default.removeItem(at: folder("tmp"))
            try Data().write(to: database.directory.appending(path: "developer/tmp"))
        case "no place for the snapshot":
            try block("medata.sqlite")
        case "no place for the manifest":
            try block("manifest.json")
        default:
            break
        }
        let publish = Task { [outbox] in
            if cause == "cancelled" { withUnsafeCurrentTask { $0?.cancel() } }
            await outbox.publish()
        }
        await publish.value
        #expect(files("outbox") == [] && files("tmp") == [])
        #expect(database.errors.all.count == 1 && database.errors.all.first?.hasPrefix("event=outbox.failed code=") == true)
    }

    /// A folder with something in it stands where the file is to go.
    private func block(_ name: String) throws {
        let place = folder("outbox").appending(path: name)
        try FileManager.default.removeItem(at: place)
        try FileManager.default.createDirectory(at: place.appending(path: "x"), withIntermediateDirectories: true)
    }

    // MARK: deletions

    @Test func aDeletionTakesTheSnapshotAndTheManifestAndTheNextPublishWritesThem() async throws {
        try database.insertEvent(UUID())
        let event = try #require(try database.read { try Int64.fetchOne($0, sql: "SELECT seq FROM event") })
        await outbox.publish()
        let deletion = RecordDeletion(
            storage: database.storage, log: database.log, artefacts: ArtefactStore(directory: database.directory), developerMode: developerMode,
            exportDirectory: database.directory.appending(path: "export", directoryHint: .isDirectory),
            dropOutboxSnapshot: { [outbox] in await outbox.withdraw() }
        )
        try await deletion.delete(.rows(events: [event], readings: []))
        await deletion.settled()
        #expect(files("outbox") == [])

        await outbox.publish()
        #expect(files("outbox") == ["manifest.json", "medata.sqlite"])
        #expect(try strings("SELECT id FROM event") == [])
    }

    @Test func withNothingPublishedThereIsNothingToWithdraw() async {
        await outbox.withdraw()
        #expect(files("outbox") == [] && database.lines.all == [])
    }
}
