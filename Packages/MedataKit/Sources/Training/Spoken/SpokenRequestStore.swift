import CryptoKit
import Foundation
import GRDB
import Platform
import Records

/// A spoken request that reached Medata, with what became of it (voice 7.2). One JSON file under
/// `developer/spoken/`.
public struct SpokenRequestRecord: Sendable, Equatable, Identifiable, PullFile {
    public enum Route: String, Codable, Sendable {
        /// A shortcut's run arrives as Siri's does.
        case siri, dictation
    }

    public enum Outcome: String, Codable, Sendable {
        case recorded
        /// The write threw, so nothing was recorded.
        case failed
        /// The user left a question unanswered.
        case abandoned
        case undone
    }

    /// The food a source gave.
    public struct Matched: Codable, Sendable, Equatable {
        public var food: String
        public var source: String
        /// `quickAdd`, `table`, `publisher`, `model` or `estimate`.
        public var sourceKind: String
        /// Nil where the source gives a serving and not its weight.
        public var grams: Double?
        /// Whether the user said the amount; otherwise it is a usual serving.
        public var isStated: Bool

        public init(food: String, source: String, sourceKind: String, grams: Double?, isStated: Bool) {
            self.food = food
            self.source = source
            self.sourceKind = sourceKind
            self.grams = grams
            self.isStated = isStated
        }
    }

    /// What a record held when it was stored, which a later edit is told by.
    public struct Stored: Codable, Sendable, Equatable {
        public var value: Double?
        public var kind: String?
        /// Kept to the second.
        public var time: Date

        public init(value: Double?, kind: String?, time: Date) {
            self.value = value
            self.kind = kind
            self.time = time
        }
    }

    public let id: UUID
    /// Kept to the second.
    public var at: Date
    public var route: Route
    /// Its name in `Requests.json`.
    public var request: String
    /// Siri's values as they arrived, or the dictated words under `text`.
    public var received: [String: Detail.Value]
    /// What was asked for when the user left it.
    public var missing: String?
    public var matched: Matched?
    public var recorded: Stored?
    /// What was said of it.
    public var line: String?
    /// The stored record; nil where there is none, and once it is undone.
    public var record: RecordRef?
    public var outcome: Outcome
    public var buildStamp: String

    public init(
        id: UUID = UUID(), at: Date, route: Route, request: String, received: [String: Detail.Value], missing: String? = nil,
        matched: Matched? = nil, recorded: Stored? = nil, line: String? = nil, record: RecordRef? = nil, outcome: Outcome,
        buildStamp: String = BuildInfo.stamp
    ) {
        self.id = id
        self.at = at
        self.route = route
        self.request = request
        self.received = received
        self.missing = missing
        self.matched = matched
        self.recorded = recorded
        self.line = line
        self.record = record
        self.outcome = outcome
        self.buildStamp = buildStamp
    }
}

/// The spoken requests developer mode keeps, a JSON file each in `developer/spoken/` (voice design,
/// What is kept of a request). A failure is logged and changes nothing the user sees.
public struct SpokenRequestStore: Sendable {
    private let storage: Storage
    private let developerMode: DeveloperMode
    private let log: Log
    private let folder: URL

    public init(storage: Storage, developerMode: DeveloperMode, log: Log = Log(category: "voice")) {
        self.storage = storage
        self.developerMode = developerMode
        self.log = log
        folder = storage.developer.appending(path: "spoken", directoryHint: .isDirectory)
    }

    /// Writes nothing while developer mode is off.
    @MainActor public func keep(_ request: SpokenRequestRecord) {
        if developerMode.isOn { write(request) }
    }

    /// Marks the request that made the record as undone, whether developer mode is on or off, and
    /// gives it as it was. To be called before the record is deleted: `cleanUp`, which follows a
    /// deletion, removes a request that still names it. `putBack` is for a deletion that failed.
    public func markUndone(_ record: RecordRef) -> SpokenRequestRecord? {
        guard let kept = requests().first(where: { $0.record == record }) else { return nil }
        var undone = kept
        undone.record = nil
        undone.outcome = .undone
        write(undone)
        return kept
    }

    public func putBack(_ request: SpokenRequestRecord) {
        write(request)
    }

    /// Removes each request whose record is no longer stored: it was deleted in Records. One that
    /// names no record stays. Runs after every deletion and at launch.
    public func cleanUp() {
        do {
            let named = requests().compactMap { request in request.record.map { (request.id, $0) } }
            guard !named.isEmpty else { return }
            let gone = try storage.database.read { db in
                try named.filter { _, record in
                    switch record {
                    case .event(let id): try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM event WHERE id = ?)", arguments: [id.uuidString]) == false
                    case .reading(let seq): try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM reading WHERE seq = ?)", arguments: [seq]) == false
                    }
                }
            }
            for (id, _) in gone { try FileManager.default.removeItem(at: file(id)) }
        } catch {
            log.error("voice.cleanup_failed")
        }
    }

    /// Every request that can be read.
    func requests() -> [SpokenRequestRecord] {
        ((try? files()) ?? []).compactMap { try? SpokenRequestRecord(json: Data(contentsOf: $0)) }
    }

    /// Each request that can be read, for a pull's manifest.
    func whole() throws -> [PullManifest.Spoken] {
        try files().compactMap { file in
            guard let json = try? Data(contentsOf: file), let request = try? SpokenRequestRecord(json: json) else { return nil }
            return PullManifest.Spoken(id: request.id, bytes: json.count, sha256: SHA256.hash(data: json).hex)
        }
    }

    private func write(_ request: SpokenRequestRecord) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try request.encoded().write(to: file(request.id), options: .atomic)
        } catch {
            log.error("voice.keep_failed")
        }
    }

    private func files() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
    }

    private func file(_ id: UUID) -> URL {
        folder.appending(path: "\(id.uuidString).json")
    }
}

extension SpokenRequestStore: CollectedKindStore {
    public var kind: CollectedKind { .spokenRequests }

    public func summary() -> (count: Int, bytes: Int64) {
        let files = (try? files()) ?? []
        return (files.count, files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) })
    }

    /// Nothing: no spoken request makes a meal, and `cleanUp` follows a deletion.
    public func delete(meal: UUID) {}

    public func deleteAll() throws {
        for file in try files() { try FileManager.default.removeItem(at: file) }
    }
}
