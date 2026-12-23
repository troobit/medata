import CryptoKit
import Foundation
import GRDB
import Platform

/// The notes, a JSON file and a screenshot for each, in `developer/notes/` (training design, Phone: files).
public struct NoteStore: Sendable {
    private let storage: Storage
    private let log: Log
    private let folder: URL

    public init(storage: Storage, log: Log = Log(category: "training")) {
        self.storage = storage
        self.log = log
        folder = storage.developer.appending(path: "notes", directoryHint: .isDirectory)
    }

    /// Writes the screenshot, then the note, each by a rename, so a note that is there is complete.
    /// A throw leaves neither (10.9).
    public func save(_ note: Note, screenshot: Data?) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var note = note
        let image = file(note.id, "png")
        do {
            if let screenshot {
                note.screenshot = Note.Screenshot(file: image.lastPathComponent, sha256: SHA256.hash(data: screenshot).hex)
                try screenshot.write(to: image, options: .atomic)
            }
            try note.encoded().write(to: file(note.id, "json"), options: .atomic)
        } catch {
            try? remove(image)
            throw error
        }
    }

    /// Removes each file that is no note's, as a screenshot whose note was never written, and each
    /// note whose attempt has neither a meal nor a log row: its meal was deleted, and the note was
    /// not removed with it (records 10.9). For launch, before a note can be saved.
    public func cleanUp() {
        do {
            let ids = Set(try files().filter { $0.pathExtension == "json" }.map(Self.name))
            for file in try files() where !ids.contains(Self.name(file)) || !["json", "png"].contains(file.pathExtension) {
                try remove(file)
            }
            let linked = try notes().compactMap { note in note.link?.attempt.map { (note.id, $0) } }
            guard !linked.isEmpty else { return }
            let gone = try storage.database.read { db in
                try linked.filter { _, attempt in
                    try Bool.fetchOne(
                        db, sql: "SELECT EXISTS (SELECT 1 FROM event WHERE id = ?1) OR EXISTS (SELECT 1 FROM estimation_log WHERE attempt = ?1)",
                        arguments: [attempt.uuidString]
                    ) == false
                }
            }
            for (note, _) in gone { try remove(note) }
        } catch {
            log.error("note.cleanup_failed")
        }
    }

    /// Every note that can be read.
    func notes() throws -> [Note] {
        try files().filter { $0.pathExtension == "json" }.compactMap { try? Note(json: Data(contentsOf: $0)) }
    }

    /// Each note that is whole, for a pull's manifest: one that can be read, with the screenshot it names.
    func listed() throws -> [PullManifest.Note] {
        try files().filter { $0.pathExtension == "json" }.compactMap { file in
            guard let json = try? Data(contentsOf: file), let note = try? Note(json: json) else { return nil }
            var listed = PullManifest.Note(id: note.id, json: .init(bytes: json.count, sha256: SHA256.hash(data: json).hex))
            if let screenshot = note.screenshot {
                let image = folder.appending(path: screenshot.file)
                guard let bytes = try? image.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
                listed.screenshot = .init(bytes: bytes, sha256: screenshot.sha256)
            }
            return listed
        }
    }

    private func files() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
    }

    private func file(_ id: UUID, _ type: String) -> URL {
        folder.appending(path: "\(id.uuidString).\(type)")
    }

    private static func name(_ file: URL) -> String {
        file.deletingPathExtension().lastPathComponent
    }

    /// The note goes first: a screenshot left alone is removed at the next launch.
    private func remove(_ id: UUID) throws {
        try remove(file(id, "json"))
        try remove(file(id, "png"))
    }

    private func remove(_ file: URL) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }
}

extension NoteStore: CollectedKindStore {
    public var kind: CollectedKind { .notes }

    public func summary() -> (count: Int, bytes: Int64) {
        let files = (try? files()) ?? []
        let bytes = files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        return (files.count { $0.pathExtension == "json" }, bytes)
    }

    /// The notes linked to the meal, with their screenshots.
    public func delete(meal: UUID) throws {
        for note in try notes() where note.link?.attempt == meal { try remove(note.id) }
    }

    public func deleteAll() throws {
        for file in try files() { try remove(file) }
    }
}
