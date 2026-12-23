import Estimation
import Foundation
import GRDB
import Platform

/// Keeps each attempt while developer mode is on: its row of the estimation log and its capture
/// bundle (training design, Recording an attempt). It is told of an attempt once its result is on
/// screen, returns at once, and every failure ends here, in the log (9.6, 11.5).
public struct AttemptRecorder: AttemptObserver {
    /// Runs the work to its end, after the app has left the foreground too, and cancels it where
    /// the system's time runs out first.
    public typealias Background = @Sendable (_ work: @escaping @Sendable () async -> Void) async -> Void

    /// The `Capture bundles` switch, on where nothing is stored (9.2).
    public static let captureBundlesKey = "captureBundles"
    /// Below this no bundle is written (11.6).
    private static let leastFreeBytes: Int64 = 1_000_000_000

    private let storage: Storage
    private let entries: EstimationLogStore
    private let bundles: BundleStore
    private let developerMode: DeveloperMode
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let freeBytes: @Sendable () -> Int64
    private let inBackground: Background
    private let log: Log

    /// `freeBytes` is the phone's free storage, read for each attempt.
    public init(
        storage: Storage, bundles: BundleStore, developerMode: DeveloperMode, defaults: UserDefaults = .standard,
        freeBytes: (@Sendable () -> Int64)? = nil, inBackground: @escaping Background, log: Log = Log(category: "training")
    ) {
        self.storage = storage
        entries = EstimationLogStore(storage: storage)
        self.bundles = bundles
        self.developerMode = developerMode
        self.defaults = defaults
        self.freeBytes = freeBytes ?? { [folder = storage.developer] in Self.freeBytes(at: folder) }
        self.inBackground = inBackground
        self.log = log
    }

    /// Returns at once. The task it gives ends when everything of the attempt is written.
    @discardableResult
    public func record(_ attempt: AttemptRecord, remote: RemoteSummary?) -> Task<Void, Never> {
        let told = ContinuousClock.now
        return Task.detached(priority: .utility) {
            await inBackground { await write(attempt, remote: remote, told: told) }
        }
    }

    public func attemptFinished(_ record: AttemptRecord) {
        self.record(record, remote: RemoteSummary(record))
    }

    /// Nothing is left to do: `recordMeal` tied the attempt's row to its meal in its own write.
    public func mealRecorded(attempt: UUID) {}

    private func write(_ attempt: AttemptRecord, remote: RemoteSummary?, told: ContinuousClock.Instant) async {
        guard await developerMode.isOn else { return }
        let id = attempt.input.attempt
        let bundle = bundleState()
        do {
            try insert(EstimationLogEntry(attempt: attempt, remote: remote, bundle: bundle))
        } catch {
            log.error("log_entry.failed", .id(id), Self.code(error))
            return
        }
        guard bundle == .pending else { return }
        log.info("bundle.started", .id(id), .ms(since: told))
        do {
            try await bundles.write(attempt)
        } catch {
            log.error("bundle.failed", .id(id), Self.code(error))
            // Where this fails too, the row is still `pending` and the next launch makes it `failed`.
            try? setFailed(id)
        }
    }

    private func bundleState() -> BundleState {
        let isOn = defaults.object(forKey: Self.captureBundlesKey) == nil || defaults.bool(forKey: Self.captureBundlesKey)
        return if !isOn { .off } else if freeBytes() < Self.leastFreeBytes { .skipped } else { .pending }
    }

    // Not `async`, so that a task cancelled in the background still writes.
    private func insert(_ entry: EstimationLogEntry) throws {
        try storage.database.write { try entries.insert(entry, in: $0) }
    }

    private func setFailed(_ attempt: UUID) throws {
        try storage.database.write { try entries.setBundle(.failed, attempt: attempt, in: $0) }
    }

    /// Where the system does not say, the write is tried: one that does not fit fails by itself.
    static func freeBytes(at folder: URL) -> Int64 {
        var folder = folder
        folder.removeAllCachedResourceValues()
        return (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
    }

    private static func code(_ error: any Error) -> LogField {
        let error = error as NSError
        return .code("\(error.domain).\(error.code)")
    }
}
