import CryptoKit
import Estimation
import Foundation
import GRDB
import Platform
import Records
import Synchronization

/// Writes capture bundles, one at a time, and keeps the `bundle` table that lists them (training
/// design, Bundles). A bundle is written once: nothing here opens one that exists for writing (11.4).
public actor BundleStore {
    private let storage: Storage
    private let entries: EstimationLogStore
    private let inputs: KeptInputs
    private let log: Log
    private let bundles: URL
    private let temporary: URL

    public init(storage: Storage, log: Log = Log(category: "training")) {
        self.storage = storage
        self.log = log
        entries = EstimationLogStore(storage: storage)
        inputs = KeptInputs(storage: storage, log: log)
        bundles = storage.developer.appending(path: "bundles", directoryHint: .isDirectory)
        temporary = storage.developer.appending(path: "tmp", directoryHint: .isDirectory)
    }

    /// Writes the attempt's bundle to `tmp/`, then, in one database write, moves it into
    /// `bundles/`, adds its row and sets the attempt's log row to `written`. So the file is in
    /// `bundles/` only complete, and only with its row.
    ///
    /// Where the attempt's log row has gone, as its meal was deleted meanwhile, nothing is kept.
    /// Gives whether the bundle is kept. Throws where the attempt has a bundle already, which is left as it is, and where anything
    /// cannot be written, leaving no file.
    @discardableResult
    public func write(_ attempt: AttemptRecord) throws -> Bool {
        let start = ContinuousClock.now
        let (bytes, peak) = try Self.peakMemory { try place(attempt) }
        guard let bytes else { return false }
        log.info(
            "bundle.written", .id(attempt.input.attempt), .named("bytes", .count(bytes)), .ms(since: start), .named("peak_memory_bytes", .count(peak))
        )
        return true
    }

    /// The bundle's size, or nothing where it is not kept.
    private func place(_ attempt: AttemptRecord) throws -> Int? {
        let id = attempt.input.attempt
        for folder in [bundles, temporary] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let partial = temporary.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: partial) }
        try CaptureBundle.write(attempt, to: partial)
        let written = try SHA256.file(partial)

        let file = bundles.appending(path: Self.name(id))
        var isPlaced = false
        do {
            try storage.database.write { db in
                guard try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM estimation_log WHERE attempt = ?)", arguments: [id.uuidString]) == true
                else { return }
                try db.execute(
                    sql: "INSERT INTO bundle (attempt, bytes, sha256, written_at) VALUES (?, ?, ?, ?)",
                    arguments: [id.uuidString, written.bytes, written.sha256, Date.now.milliseconds]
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
        return isPlaced ? written.bytes : nil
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

    /// Deletes the attempt's bundle with its row, where the row has this checksum, and gives its
    /// size; nothing where there is no such row.
    nonisolated func delete(_ attempt: UUID, sha256: String) throws -> Int? {
        let bytes = try storage.database.write { db in
            let row = "FROM bundle WHERE attempt = ? AND sha256 = ?"
            let bytes = try Int.fetchOne(db, sql: "SELECT bytes \(row)", arguments: [attempt.uuidString, sha256])
            try db.execute(sql: "DELETE \(row)", arguments: [attempt.uuidString, sha256])
            return bytes
        }
        if bytes != nil { try delete(meal: attempt) }
        return bytes
    }

    /// Runs `work`, and gives its result with the most memory the app held while it ran, in bytes:
    /// its footprint, which is what iOS limits, read at both ends and every 10 ms between.
    static func peakMemory<Value>(during work: () throws -> Value) rethrows -> (value: Value, bytes: Int) {
        let peak = Mutex(footprint())
        let reading = Task.detached {
            while !Task.isCancelled {
                peak.withLock { $0 = max($0, footprint()) }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        defer { reading.cancel() }
        let value = try work()
        return (value, peak.withLock { max($0, footprint()) })
    }

    /// 0 where the system does not say.
    private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutableBytes(of: &info) { bytes in
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), bytes.bindMemory(to: integer_t.self).baseAddress, &count)
        }
        return status == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    private static func name(_ attempt: UUID) -> String {
        "\(attempt.uuidString).medatabundle"
    }

    private static func files(in folder: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    }
}

extension BundleStore: CollectedKindStore {
    public nonisolated var kind: CollectedKind { .bundles }

    public nonisolated func summary() -> (count: Int, bytes: Int64) {
        storage.summary(of: "bundle", size: "bytes")
    }

    /// The bundle's row went with the meal's event, by the cascade; its file goes here, with its kept input.
    public nonisolated func delete(meal: UUID) throws {
        inputs.remove(meal)
        let file = bundles.appending(path: Self.name(meal))
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }

    /// The rows go first: a file left with none is removed at the next launch.
    public nonisolated func deleteAll() throws {
        try storage.deleteAll(from: "bundle")
        inputs.attempts().forEach(inputs.remove)
        for file in try Self.files(in: bundles) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
