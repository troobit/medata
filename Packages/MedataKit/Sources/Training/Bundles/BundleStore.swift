import CryptoKit
import Estimation
import Foundation
import GRDB
import Platform
import Records

/// Writes capture bundles, one at a time, and keeps the `bundle` table that lists them (training
/// design, Bundles). A bundle is written once: nothing here opens one that exists for writing (11.4).
public actor BundleStore {
    private let storage: Storage
    private let entries: EstimationLogStore
    private let log: Log
    private let bundles: URL
    private let temporary: URL

    public init(storage: Storage, log: Log = Log(category: "training")) {
        self.storage = storage
        self.log = log
        entries = EstimationLogStore(storage: storage)
        bundles = storage.developer.appending(path: "bundles", directoryHint: .isDirectory)
        temporary = storage.developer.appending(path: "tmp", directoryHint: .isDirectory)
    }

    /// Writes the attempt's bundle to `tmp/`, then, in one database write, moves it into
    /// `bundles/`, adds its row and sets the attempt's log row to `written`. So the file is in
    /// `bundles/` only complete, and only with its row.
    ///
    /// Where the attempt's log row has gone, as its meal was deleted meanwhile, nothing is kept.
    /// Throws where the attempt has a bundle already, which is left as it is, and where anything
    /// cannot be written, leaving no file.
    public func write(_ attempt: AttemptRecord) throws {
        let id = attempt.input.attempt
        for folder in [bundles, temporary] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let partial = temporary.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: partial) }
        try CaptureBundle.write(attempt, to: partial)
        let (bytes, sha256) = try Self.checksum(partial)

        let file = bundles.appending(path: Self.name(id))
        var isPlaced = false
        do {
            try storage.database.write { db in
                guard try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM estimation_log WHERE attempt = ?)", arguments: [id.uuidString]) == true
                else { return }
                try db.execute(
                    sql: "INSERT INTO bundle (attempt, bytes, sha256, written_at) VALUES (?, ?, ?, ?)",
                    arguments: [id.uuidString, bytes, sha256, Date.now.milliseconds]
                )
                try entries.setBundle(.written, attempt: id, in: db)
                // Last, and a link and not a rename, which would replace a file that is there.
                try FileManager.default.linkItem(at: partial, to: file)
                isPlaced = true
            }
        } catch {
            if isPlaced { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }

    /// Empties `tmp/`, removes each file of `bundles/` that has no row and makes each log row still
    /// `pending` `failed`: what a write that was cut short left, and the bundles of deleted meals.
    /// For launch, before any bundle is written.
    public nonisolated func cleanUp() {
        do {
            for file in try Self.files(in: temporary) {
                try FileManager.default.removeItem(at: file)
            }
            let kept = try storage.database.read { try String.fetchSet($0, sql: "SELECT attempt || '.medatabundle' FROM bundle") }
            for file in try Self.files(in: bundles) where !kept.contains(file.lastPathComponent) {
                try FileManager.default.removeItem(at: file)
            }
            try storage.database.write { try entries.failPending(in: $0) }
        } catch {
            log.error("bundle.cleanup_failed")
        }
    }

    private static func name(_ attempt: UUID) -> String {
        "\(attempt.uuidString).medatabundle"
    }

    private static func files(in folder: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    }

    /// Read back from the file a megabyte at a time.
    private static func checksum(_ file: URL) throws -> (bytes: Int, sha256: String) {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var (hash, bytes) = (SHA256(), 0)
        while let piece = try handle.read(upToCount: 1 << 20), !piece.isEmpty {
            hash.update(data: piece)
            bytes += piece.count
        }
        return (bytes, hash.finalize().hex)
    }
}

extension BundleStore: CollectedKindStore {
    public nonisolated var kind: CollectedKind { .bundles }

    public nonisolated func summary() -> (count: Int, bytes: Int64) {
        storage.summary(of: "bundle", size: "bytes")
    }

    /// The bundle's row went with the meal's event, by the cascade; its file goes here.
    public nonisolated func delete(meal: UUID) throws {
        let file = bundles.appending(path: Self.name(meal))
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }

    /// The rows go first: a file left with none is removed at the next launch.
    public nonisolated func deleteAll() throws {
        try storage.deleteAll(from: "bundle")
        for file in try Self.files(in: bundles) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
