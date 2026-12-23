import Foundation
import Platform

/// Removes from the phone the bundles a wired pull has checked its copies of (training 15.9;
/// training design, Outbox and inbox). An actor, so two readings of the folder never overlap.
public actor Inbox {
    private let bundles: BundleStore
    private let log: Log
    private let folder: URL

    public init(storage: Storage, bundles: BundleStore, log: Log = Log(category: "training")) {
        self.bundles = bundles
        self.log = log
        folder = PullFolder.url(in: storage).appending(path: PullFolder.inbox, directoryHint: .isDirectory)
    }

    /// For each `pulled-<id>.json` with its `pulled-<id>.ready`, deletes the bundles it lists that
    /// have the listed checksum, then the two files. A list that cannot be read, or a bundle that
    /// cannot be deleted, leaves them for the next time.
    public func process() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var (removed, bytes) = (0, 0)
        for list in files where list.lastPathComponent.hasPrefix("pulled-") && list.pathExtension == "json" {
            let ready = list.deletingPathExtension().appendingPathExtension("ready")
            guard FileManager.default.fileExists(atPath: ready.path) else { continue }
            do {
                for bundle in try PulledBundles(json: Data(contentsOf: list)).bundles {
                    if let size = try bundles.delete(bundle.attempt, sha256: bundle.sha256) { (removed, bytes) = (removed + 1, bytes + size) }
                }
                // This one first: a list left alone deletes nothing.
                try FileManager.default.removeItem(at: ready)
                try FileManager.default.removeItem(at: list)
            } catch {
                let error = error as NSError
                log.error("inbox.failed", .code("\(error.domain).\(error.code)"))
            }
        }
        log.info("inbox.processed", .count(removed), .named("bytes", .count(bytes)))
    }
}
