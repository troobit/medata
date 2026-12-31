import CryptoKit
import Foundation
import GRDB
import Platform
import Records

/// One spoken request that reached Medata, and what became of it (voice 7.2; voice design, What is kept
/// of a request).
public struct SpokenRequestRecord: Sendable, Equatable, Identifiable, PullFile {
    /// A shortcut's run arrives as Siri's does.
    public enum Route: String, Codable, Sendable {
        case siri, dictation
    }

    public enum Outcome: String, Codable, Sendable {
        case recorded, failed, abandoned, undone
    }

    /// The food the lookup matched and where its figure is from.
    public struct Matched: Codable, Sendable, Equatable {
        public var food: String
        /// The source's name as it is shown, `CoFID 2021`, and its kind, `table`.
        public var source: String
        public var sourceKind: String
        /// Nil where the source gives no weight.
        public var grams: Double?
        /// Whether the amount was said; otherwise it is one usual serving.
        public var amountSaid: Bool

        public init(food: String, source: String, sourceKind: String, grams: Double?, amountSaid: Bool) {
            self.food = food
            self.source = source
            self.sourceKind = sourceKind
            self.grams = grams
            self.amountSaid = amountSaid
        }
    }

    /// The stored record's value, kind and time as the request left them, to the second.
    public struct Stored: Codable, Sendable, Equatable {
        public var value: Double?
        public var kind: String?
        public var time: Date

        public init(value: Double?, kind: String?, time: Date) {
            self.value = value
            self.kind = kind
            self.time = time
        }
    }

    public let id: UUID
    public var at: Date
    public var route: Route
    /// The request's name in the description: `dose`, `food`, …
    public var request: String
    /// Siri's values as they arrived, or the dictated text under `text`.
    public var received: [String: Detail.Value]
    /// What was asked for when it was abandoned.
    public var missing: String?
    public var matched: Matched?
    public var recorded: Stored?
    /// What was said of the record.
    public var line: String?
    /// The stored record; nil once undone.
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

/// The kept requests, a JSON file each, in `developer/spoken/`.
public struct SpokenRequestStore: Sendable {
    private let storage: Storage
    private let developerMode: @Sendable () -> Bool
    private let log: Log
    private let folder: URL

    /// `developerMode` gives the switch as it is at that moment.
    public init(storage: Storage, developerMode: @escaping @Sendable () -> Bool, log: Log = Log(category: "voice")) {
        self.storage = storage
        self.developerMode = developerMode
        self.log = log
        folder = storage.developer.appending(path: "spoken", directoryHint: .isDirectory)
    }

    /// Writes nothing while developer mode is off. A failure is logged and nothing else.
    public func keep(_ record: SpokenRequestRecord) {
        guard developerMode() else { return }
        write(record)
    }

    /// Marks the requests that name the record: the outcome is set and the record cleared, so the request
    /// names no stored record and stays (voice Q8). Gives them as they were.
    @discardableResult
    public func markUndone(_ ref: RecordRef) -> [SpokenRequestRecord] {
        let named = records().filter { $0.record == ref }
        for var record in named {
            (record.outcome, record.record) = (.undone, nil)
            write(record)
        }
        return named
    }

    /// Writes requests back as `markUndone` gave them, where the record was not removed after all.
    public func putBack(_ records: [SpokenRequestRecord]) {
        records.forEach(write)
    }

    /// Removes each kept request whose record is no longer stored, and each file that is no request's.
    /// Run after every deletion and at launch, with the switch on or off.
    public func cleanUp() {
        do {
            let files = try files()
            guard !files.isEmpty else { return }
            let kept = Dictionary(files.compactMap { file in Self.read(file).map { (file, $0) } }) { first, _ in first }
            let gone = try storage.database.read { db in
                try kept.filter { _, record in
                    switch record.record {
                    case .event(let id): try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM event WHERE id = ?)", arguments: [id.uuidString]) == false
                    case .reading(let seq): try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM reading WHERE seq = ?)", arguments: [seq]) == false
                    case nil: false
                    }
                }
            }
            for file in files where kept[file] == nil || gone[file] != nil {
                try FileManager.default.removeItem(at: file)
            }
        } catch {
            log.error("voice.cleanup_failed")
        }
    }

    /// Each request that can be read, for a pull's manifest, with its file's size and checksum.
    public func whole() -> [PullManifest.Spoken] {
        ((try? files()) ?? []).compactMap { file in
            guard let json = try? Data(contentsOf: file), let record = try? SpokenRequestRecord(json: json) else { return nil }
            return PullManifest.Spoken(id: record.id, bytes: json.count, sha256: SHA256.hash(data: json).hex)
        }
    }

    /// Every request that can be read.
    func records() -> [SpokenRequestRecord] {
        ((try? files()) ?? []).compactMap(Self.read)
    }

    private static func read(_ file: URL) -> SpokenRequestRecord? {
        try? SpokenRequestRecord(json: Data(contentsOf: file))
    }

    /// By a rename, so a request that is there is complete.
    private func write(_ record: SpokenRequestRecord) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try record.encoded().write(to: folder.appending(path: "\(record.id.uuidString).json"), options: .atomic)
        } catch {
            log.error("voice.keep_failed")
        }
    }

    private func files() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
    }
}

extension SpokenRequestStore: CollectedKindStore {
    public var kind: CollectedKind { .spokenRequests }

    public func summary() -> (count: Int, bytes: Int64) {
        let files = (try? files()) ?? []
        return (files.count, files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) })
    }

    /// A request is of no meal: the one of a deleted record goes by `cleanUp`.
    public func delete(meal: UUID) throws {}

    public func deleteAll() throws {
        for file in try files() { try FileManager.default.removeItem(at: file) }
    }
}
