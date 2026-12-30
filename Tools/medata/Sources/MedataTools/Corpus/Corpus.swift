import Foundation
import GRDB
import Training

/// The one folder on the Mac that holds what was pulled from the phone (training design, Mac:
/// corpus): the bundles, the notes, the kept spoken requests, the latest snapshot of the phone's database, and the index
/// that lists them.
struct Corpus {
    /// `corpus.json`.
    private struct Description: Codable {
        var format = 1
    }

    static let snapshot = "snapshot/medata.sqlite"

    let folder: URL
    let index: DatabaseQueue

    /// Makes an empty corpus. `corpus.json` is last, so a folder without it is no corpus.
    static func create(at folder: URL) throws {
        guard try files(in: folder).isEmpty else { throw Refusal("\(folder.path(percentEncoded: false)): not empty") }
        for name in ["captures", "notes", "remote", "snapshot", "spoken", "staging"] {
            try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
        }
        let index = try DatabaseQueue(path: folder.appending(path: "index.sqlite").path(percentEncoded: false))
        try index.write(CorpusIndex.create)
        try index.close()
        try JSONEncoder.file.encode(Description()).write(to: folder.appending(path: "corpus.json"), options: .atomic)
    }

    /// Opens a corpus. A folder whose `corpus.json` is missing or names another format is refused.
    init(_ folder: URL) throws {
        let place = folder.path(percentEncoded: false)
        guard let description = try? Data(contentsOf: folder.appending(path: "corpus.json")) else {
            throw Refusal("\(place): no corpus; `medata corpus init` makes one")
        }
        guard (try? JSONDecoder().decode(Description.self, from: description))?.format == Description().format else {
            throw Refusal("\(place): a corpus of another format")
        }
        self.folder = folder
        index = try DatabaseQueue(path: folder.appending(path: "index.sqlite").path(percentEncoded: false))
        // The kept spoken requests have their folder and table from the opening, where the corpus was made without.
        try FileManager.default.createDirectory(at: folder.appending(path: "spoken"), withIntermediateDirectories: true)
        try index.write(CorpusIndex.createSpoken)
    }

    // MARK: Files

    static func bundle(_ attempt: UUID) -> String { "captures/\(attempt.uuidString).medatabundle" }
    static func phoneRuns(_ attempt: UUID) -> String { "phone-runs/\(attempt.uuidString)" }
    static func note(_ id: UUID) -> String { "notes/\(id.uuidString).json" }
    static func screenshot(_ id: UUID) -> String { "notes/\(id.uuidString).png" }
    static func spoken(_ id: UUID) -> String { "spoken/\(id.uuidString).json" }

    /// A path in the corpus, as the functions above give it.
    subscript(_ path: String) -> URL {
        folder.appending(path: path)
    }

    /// The paths of the bundles, notes and kept requests the corpus holds: those the index lists that
    /// are there, a note with its screenshot or not at all.
    func files(_ db: Database) throws -> Set<String> {
        let bundles = try UUID.fetchAll(db, sql: "SELECT attempt FROM captures WHERE has_bundle").map { [Self.bundle($0)] }
        let notes = try Row.fetchAll(db, sql: "SELECT id, screenshot IS NOT NULL AS has_screenshot FROM notes").map { row in
            [Self.note(row["id"])] + (row["has_screenshot"] ? [Self.screenshot(row["id"])] : [])
        }
        let spoken = try UUID.fetchAll(db, sql: "SELECT id FROM spoken").map { [Self.spoken($0)] }
        return Set((bundles + notes + spoken).filter { $0.allSatisfy { self[$0].isThere } }.joined())
    }

    /// What a folder holds; nothing where there is no folder.
    static func files(in folder: URL) throws -> [URL] {
        guard folder.isThere else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    }

    // MARK: Changing it

    /// Removes a capture with everything joined to it: its bundle, its notes, what remote models
    /// answered for it, the reports of its phone runs, and its rows (15.8). False where the index has none.
    ///
    /// The files go first. Stopped before the rows have gone, the same removal can be asked for again.
    func remove(_ attempt: UUID, in db: Database) throws -> Bool {
        guard try CaptureRow.exists(db, key: attempt.uuidString) else { return false }
        let notes = try UUID.fetchAll(db, sql: "SELECT id FROM notes WHERE attempt = ?", arguments: [attempt.uuidString])
        for path in [Self.bundle(attempt), "remote/\(attempt.uuidString)", Self.phoneRuns(attempt)] + notes.flatMap({ [Self.note($0), Self.screenshot($0)] }) {
            try self[path].removeIfThere()
        }
        return try CaptureRow.deleteOne(db, key: attempt.uuidString)
    }

    /// Stores what a capture may be used for; nothing for no use. False where the index has none.
    func use(_ attempt: UUID, for use: CaptureUse?, in db: Database) throws -> Bool {
        try db.execute(sql: "UPDATE captures SET use = ? WHERE attempt = ?", arguments: [use?.rawValue, attempt.uuidString])
        return db.changesCount > 0
    }
}

extension URL {
    var isThere: Bool { FileManager.default.fileExists(atPath: path(percentEncoded: false)) }

    func removeIfThere() throws {
        if isThere { try FileManager.default.removeItem(at: self) }
    }

    /// Puts a file, or a folder, in the place of one that is there, in one step.
    func rename(onto place: URL) throws {
        guard Darwin.rename(path(percentEncoded: false), place.path(percentEncoded: false)) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }

    /// The SHA-256 of a file; nothing where it cannot be read.
    var checksum: String? { try? Data(contentsOf: self, options: .mappedIfSafe).sha256 }
}
