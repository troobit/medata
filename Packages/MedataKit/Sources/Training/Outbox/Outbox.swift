import CryptoKit
import Foundation
import GRDB
import Platform

/// Publishes what a wired pull may copy: a snapshot of the database and the manifest that names it
/// (training 15.1, 15.2; training design, Outbox and inbox). The two are in `outbox/` whole and
/// belonging together, or neither is. An actor, so a withdrawal comes after a publish under way.
public actor Outbox {
    private let storage: Storage
    private let notes: NoteStore
    private let spoken: SpokenRequestStore
    private let developerMode: DeveloperMode
    private let buildStamp: String
    private let log: Log
    private let temporary: URL
    private let snapshot: URL
    private let manifest: URL
    private let inbox: URL

    public init(
        storage: Storage, notes: NoteStore, spoken: SpokenRequestStore, developerMode: DeveloperMode, buildStamp: String = BuildInfo.stamp,
        log: Log = Log(category: "training")
    ) {
        self.storage = storage
        self.notes = notes
        self.spoken = spoken
        self.developerMode = developerMode
        self.buildStamp = buildStamp
        self.log = log
        temporary = storage.developer.appending(path: "tmp", directoryHint: .isDirectory)
        snapshot = PullFolder.url(in: storage).appending(path: PullFolder.snapshot)
        manifest = PullFolder.url(in: storage).appending(path: PullFolder.manifest)
        inbox = PullFolder.url(in: storage).appending(path: PullFolder.inbox, directoryHint: .isDirectory)
    }

    /// Takes the place of what was published before. With developer mode off there is a manifest
    /// that says so and no snapshot. One that fails, or whose task is cancelled, leaves neither.
    public func publish() async {
        let start = ContinuousClock.now
        let isOn = await developerMode.isOn
        do {
            // The inbox is where a pull of what is published leaves its list, so it is there with it.
            for folder in [temporary, manifest.deletingLastPathComponent()] + (isOn ? [inbox] : []) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            var bytes = 0
            if isOn { bytes = try publishAll() } else { try publishOff() }
            log.info("outbox.published", .named("bytes", .count(bytes)), .ms(since: start))
        } catch {
            withdraw()
            let error = error as NSError
            log.error("outbox.failed", .code("\(error.domain).\(error.code)"))
        }
    }

    /// Removes the snapshot and the manifest, so no copy a pull may take holds a record deleted
    /// since. The next publish writes them again.
    public func withdraw() {
        for file in [manifest, snapshot] {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func publishOff() throws {
        try PullManifest(publishedAt: .now, developerMode: false, buildStamp: buildStamp).encoded().write(to: manifest, options: .atomic)
        if FileManager.default.fileExists(atPath: snapshot.path) {
            try FileManager.default.removeItem(at: snapshot)
        }
    }

    /// Gives the snapshot's size.
    private func publishAll() throws -> Int {
        let (copy, list) = (temporary.appending(path: UUID().uuidString), temporary.appending(path: UUID().uuidString))
        defer {
            // SQLite's own beside the copy, where the backup was cut short.
            for file in [copy.path, copy.path + "-journal", copy.path + "-wal", copy.path + "-shm", list.path] {
                try? FileManager.default.removeItem(atPath: file)
            }
        }
        var published = PullManifest(publishedAt: .now, developerMode: true, buildStamp: buildStamp)
        // Before the copy, so that the record each one names is in it.
        published.spoken = try spoken.whole()
        try copyDatabase(to: copy, for: &published)
        let file = try SHA256.file(copy)
        published.snapshot = file
        published.notes = try notes.listed()
        try published.encoded().write(to: list)
        try FileManager.default.rename(copy, to: snapshot)
        try FileManager.default.rename(list, to: manifest)
        return file.bytes
    }

    /// The bundles are those of the copy itself, so the manifest and the snapshot say the same.
    private func copyDatabase(to file: URL, for published: inout PullManifest) throws {
        let copy = try DatabaseQueue(path: file.path)
        // In steps of 4 MB, so that one cancelled in the background ends soon.
        try storage.database.backup(to: copy, pagesPerStep: 1000) { _ in try Task.checkCancellation() }
        (published.databaseID, published.bundles) = try copy.inDatabase { db in
            // The copy is in the write-ahead mode of its source. So it is one file, and opens where nothing can be written beside it.
            try db.execute(sql: "PRAGMA journal_mode = DELETE")
            return (
                try UUID.fetchOne(db, sql: "SELECT database_id FROM training_meta"),
                try Row.fetchAll(db, sql: "SELECT attempt, bytes, sha256 FROM bundle").map {
                    PullManifest.Bundle(attempt: $0["attempt"], bytes: $0["bytes"], sha256: $0["sha256"])
                }
            )
        }
        try copy.close()
    }
}

extension FileManager {
    /// `rename(2)`, which replaces a file that is there in one step; `moveItem` refuses to.
    func rename(_ file: URL, to place: URL) throws {
        guard Darwin.rename(file.path, place.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }
}

extension SHA256 {
    /// The size and checksum of a file, read a megabyte at a time.
    static func file(_ file: URL) throws -> PullManifest.File {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var (hash, bytes) = (SHA256(), 0)
        while let piece = try handle.read(upToCount: 1 << 20), !piece.isEmpty {
            try Task.checkCancellation()
            hash.update(data: piece)
            bytes += piece.count
        }
        return PullManifest.File(bytes: bytes, sha256: hash.finalize().hex)
    }
}
