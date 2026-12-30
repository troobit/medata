import CryptoKit
import Foundation
import GRDB
import MedataKit
import Platform
import Records
@testable import Estimation
@testable import MedataTools
@testable import Training

/// The app on a phone, as far as a pull meets it: what developer mode records, by the app's own
/// stores, with its outbox and its inbox.
@MainActor
final class TestPhone {
    static let build = "abc1234-20261224-101500"

    let database: TrainingDatabase
    let bundles: BundleStore
    let notes: NoteStore
    let spoken: SpokenRequestStore
    let developerMode: DeveloperMode
    private let outbox: Outbox
    private let inbox: Inbox
    private let suite = "TestPhone-\(UUID())"

    init() throws {
        database = try TrainingDatabase()
        bundles = BundleStore(storage: database.storage, log: database.training)
        notes = NoteStore(storage: database.storage, log: database.training)
        developerMode = DeveloperMode(defaults: UserDefaults(suiteName: suite)!)
        developerMode.isOn = true
        spoken = SpokenRequestStore(storage: database.storage, developerMode: developerMode, log: database.training)
        outbox = Outbox(
            storage: database.storage, notes: notes, spoken: spoken, developerMode: developerMode, buildStamp: Self.build, log: database.training
        )
        inbox = Inbox(storage: database.storage, bundles: bundles, log: database.training)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// `developer/`.
    var folder: URL { database.storage.developer }
    /// Its container as a cable reaches it, now and later.
    var container: FakeContainer { FakeContainer(folder: folder) }

    /// The container as it is, which nothing the phone does later changes.
    func frozen() throws -> FakeContainer {
        let copy = URL.temporaryDirectory.appending(path: "phone-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: folder, to: copy)
        return FakeContainer(folder: copy, isOwn: true)
    }

    /// One run of the estimator with its log row, and its bundle and its meal where they are asked for.
    @discardableResult
    func attempt(
        _ id: UUID = UUID(), hasBundle: Bool = true, isRecorded: Bool = true, weighed: WeighedRecord? = nil,
        sources: [ModelSource] = [.bundled, .bundled, .bundled], remote: RemoteRecord? = nil, corrections: [Correction] = [],
        outcome: ((Estimate) -> EstimateOutcome)? = nil
    ) async throws -> UUID {
        var record = TestAttempt.record(id, sources: sources, outcome: outcome)
        record.remote = remote
        try database.write { try database.entries.insert(EstimationLogEntry(attempt: record, remote: RemoteSummary(record), bundle: .off), in: $0) }
        if hasBundle { try await bundles.write(record) }
        if isRecorded { try await self.record(id, weighed: weighed, remote: remote, corrections: corrections) }
        return id
    }

    /// `Record` on the review. Without a log row it is a meal made with developer mode off.
    func record(_ id: UUID, weighed: WeighedRecord? = nil, remote: RemoteRecord? = nil, corrections: [Correction] = []) async throws {
        var draft = TestAttempt.draft(id)
        (draft.remote, draft.corrections) = (remote, corrections)
        try await database.recorder.recordMeal(draft, extras: MealExtras(storage: database.storage).writing(attempt: id, entry: nil, weighed: weighed))
    }

    func weigh(_ record: WeighedRecord) throws {
        try database.write { try database.weighed.save(record, in: $0) }
    }

    @discardableResult
    func note(_ attempt: UUID? = nil, screenshot: Data? = Data("a png".utf8), text: String = "é, twice the rice") throws -> UUID {
        let link = attempt.map { Note.Link(attempt: $0, displayed: nil, statedCarbohydrate: 55) }
        let note = Note(createdAt: TestAttempt.takenAt, screen: "Capture/MealReview", text: text, buildStamp: Self.build, link: link)
        try notes.save(note, screenshot: screenshot)
        return note.id
    }

    /// The meal, and with it everything of its attempt.
    func delete(_ meal: UUID) throws {
        try database.deleteEvent(meal)
        try bundles.delete(meal: meal)
        try notes.delete(meal: meal)
    }

    /// A dose said to Siri and recorded, as its file gives it back: with times to the second.
    @discardableResult
    func dose(_ units: Double = 4, _ kind: String = "bolus", after seconds: Double = 0) throws -> SpokenRequestRecord {
        let time = TestAttempt.takenAt + seconds
        let event = UUID()
        try database.write { _ = try database.log.insert(EventDraft(id: event, type: .insulin, time: time, value: units, kind: kind), in: $0) }
        let request = SpokenRequestRecord(
            at: time, route: .siri, request: "dose", received: ["units": .number(units), "kind": .string(kind)],
            recorded: .init(value: units, kind: kind, time: time), line: "\(Int(units)) units \(kind), 08:00", record: .event(event), outcome: .recorded,
            buildStamp: Self.build
        )
        spoken.keep(request)
        return try SpokenRequestRecord(json: request.encoded())
    }

    /// Voice's undo, which deletes the record after it has marked the request.
    func undo(_ request: SpokenRequestRecord) throws {
        guard case .event(let event) = request.record else { return }
        _ = spoken.markUndone(.event(event))
        try database.deleteEvent(event)
        spoken.cleanUp()
    }

    func publish() async {
        await outbox.publish()
    }

    func open() async {
        await inbox.process()
    }

    func manifest() throws -> PullManifest {
        try PullManifest(json: Data(contentsOf: folder.appending(path: PullFolder.manifest)))
    }

    /// Has the manifest say what a test wants it to of the snapshot that is there.
    func change(_ snapshot: (URL) throws -> Void) throws {
        let file = folder.appending(path: PullFolder.snapshot)
        try snapshot(file)
        let bytes = try Data(contentsOf: file)
        var manifest = try manifest()
        manifest.snapshot?.bytes = bytes.count
        manifest.snapshot?.sha256 = bytes.sha256
        try manifest.encoded().write(to: folder.appending(path: PullFolder.manifest))
    }

    static func bundle(_ attempt: UUID) -> String { "bundles/\(attempt.uuidString).medatabundle" }
    static func note(_ id: UUID) -> String { "notes/\(id.uuidString).json" }
    static func screenshot(_ id: UUID) -> String { "notes/\(id.uuidString).png" }
    static func spoken(_ id: UUID) -> String { "spoken/\(id.uuidString).json" }
}

/// A folder standing in for `developer/` in the app's data container.
final class FakeContainer: PhoneContainer {
    struct Unreachable: Error, CustomStringConvertible {
        let description = "ERROR: the device was not found"
    }

    let folder: URL
    private let isOwn: Bool
    /// What was asked for and what was sent, by path, in order.
    var copied: [String] = []
    var sent: [String] = []
    /// Files that arrive with a byte changed, and files that do not arrive.
    var corrupted: Set<String> = []
    var failing: Set<String> = []
    var willCopy: (String) -> Void = { _ in }

    init(folder: URL, isOwn: Bool = false) {
        self.folder = folder
        self.isOwn = isOwn
    }

    deinit {
        if isOwn { try? FileManager.default.removeItem(at: folder) }
    }

    private func local(_ path: String) throws -> (name: String, file: URL) {
        let root = PullFolder.inContainer + "/"
        guard path.hasPrefix(root) else { throw Unreachable() }
        let name = String(path.dropFirst(root.count))
        return (name, folder.appending(path: name))
    }

    func copy(from path: String, to file: URL, bytes: Int?) throws {
        let (name, source) = try local(path)
        willCopy(name)
        copied.append(name)
        if failing.contains(name) { throw Unreachable() }
        var data = try Data(contentsOf: source)
        if corrupted.contains(name) { data[data.startIndex] ^= 1 }
        // As `devicectl` does, over nothing that is there.
        try data.write(to: file, options: .withoutOverwriting)
    }

    func copy(_ file: URL, to path: String) throws {
        let (name, destination) = try local(path)
        if failing.contains(where: name.hasSuffix) { throw Unreachable() }
        sent.append(name)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contentsOf: file).write(to: destination)
    }
}

/// A corpus in a temporary folder.
final class TestCorpus {
    private let temporary: TemporaryFolder
    let corpus: Corpus

    init() throws {
        temporary = try TemporaryFolder()
        try Corpus.create(at: temporary.url)
        corpus = try Corpus(temporary.url)
    }

    /// Another with the same content.
    init(copying other: TestCorpus) throws {
        temporary = try TemporaryFolder()
        try FileManager.default.removeItem(at: temporary.url)
        try FileManager.default.copyItem(at: other.corpus.folder, to: temporary.url)
        corpus = try Corpus(temporary.url)
    }

    /// One pull, with the lines it says.
    @discardableResult
    func pull(
        _ phone: FakeContainer, bundles: Bool = true, removePulled: Bool = false, say: @escaping (String) -> Void = { _ in },
        pause: @escaping () throws -> Void = {}
    ) throws -> Pull.Outcome {
        try Pull(corpus: corpus, phone: phone, device: "phone", takesBundles: bundles, removesPulled: removePulled, say: say, pause: pause).run()
    }

    func capture(_ attempt: UUID) throws -> CaptureRow? {
        try corpus.index.read { try CaptureRow.fetchOne($0, key: attempt.uuidString) }
    }

    /// The first column of what the statement gives, as text.
    func strings(_ sql: String) throws -> [String] {
        try corpus.index.read { try String.fetchAll($0, sql: sql) }
    }

    /// The synchronous overload, for tests that are asynchronous.
    func read<Value>(_ value: (Database) throws -> Value) throws -> Value {
        try corpus.index.read(value)
    }

    func execute(_ sql: String) throws {
        try corpus.index.write { try $0.execute(sql: sql) }
    }

    /// Everything the corpus holds, but which pull brought it.
    func state() throws -> CorpusState {
        try CorpusState(corpus)
    }
}

struct CorpusState: Equatable {
    /// Every file by its path, but the index, with its checksum.
    var files: [String: String] = [:]
    /// Each table's rows but those of `pulls`.
    var rows: [String: [String]] = [:]

    init(_ corpus: Corpus) throws {
        for path in try FileManager.default.subpathsOfDirectory(atPath: corpus.folder.path(percentEncoded: false)) where path != "index.sqlite" {
            files[path] = corpus[path].checksum
        }
        rows = try corpus.index.read { db in
            let tables = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name != 'pulls'")
            return try Dictionary(uniqueKeysWithValues: tables.map { table in
                (table, try Row.fetchAll(db, sql: "SELECT * FROM \(table)").map { row in
                    row.filter { $0.0 != "pull" }.map { "\($0.0)=\($0.1)" }.joined(separator: " ")
                }.sorted())
            })
        }
    }

    /// The paths under a folder of the corpus.
    func names(_ folder: String) -> Set<String> {
        Set(files.keys.filter { $0.hasPrefix("\(folder)/") }.map { String($0.dropFirst(folder.count + 1)) })
    }
}
