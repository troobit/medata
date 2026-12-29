import Estimation
import Foundation
import GRDB
import Platform

/// Keeps each attempt while developer mode is on: its row of the estimation log and its capture
/// bundle (training design, Recording an attempt). It is told of an attempt once its result is on
/// screen, returns at once, and every failure ends here, in the log (9.6, 11.5). From before the
/// estimate until the bundle is written the attempt's input is kept on disk, and `recover` makes the
/// bundle of one the app's end left there (11.8 to 11.12).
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
    private let inputs: KeptInputs
    private let developerMode: DeveloperMode
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let freeBytes: @Sendable () -> Int64
    private let inBackground: Background
    private let publish: @Sendable () async -> Void
    private let log: Log

    /// `freeBytes` is the phone's free storage, read for each attempt. `publish` is `Outbox.publish`,
    /// called after the bundle of each attempt told of, so that a pull has it at once (15.12).
    public init(
        storage: Storage, bundles: BundleStore, developerMode: DeveloperMode, defaults: UserDefaults = .standard,
        freeBytes: (@Sendable () -> Int64)? = nil, inBackground: @escaping Background,
        publish: @escaping @Sendable () async -> Void, log: Log = Log(category: "training")
    ) {
        self.storage = storage
        entries = EstimationLogStore(storage: storage)
        self.bundles = bundles
        inputs = KeptInputs(storage: storage, log: log)
        self.developerMode = developerMode
        self.defaults = defaults
        self.freeBytes = freeBytes ?? { [folder = storage.developer] in Self.freeBytes(at: folder) }
        self.inBackground = inBackground
        self.publish = publish
        self.log = log
    }

    /// Returns at once. The task it gives ends when everything of the attempt is written.
    @discardableResult
    public func record(_ attempt: AttemptRecord, remote: RemoteSummary?) -> Task<Void, Never> {
        let told = ContinuousClock.now
        return Task.detached(priority: .utility) {
            await inBackground {
                if await write(attempt, remote: remote, told: told) { await publish() }
            }
        }
    }

    /// The input is on disk when this returns, where a bundle is to be written at all.
    public func attemptStarted(_ input: CaptureInput, context: AttemptContext) async {
        guard await developerMode.isOn, bundleState() == .pending else { return }
        do {
            try inputs.keep(input, context: context)
        } catch {
            log.error("input.failed", .id(input.attempt), .code(error))
        }
    }

    public func started(_ stage: String, attempt: UUID) {
        do {
            try inputs.mark(stage, attempt: attempt)
        } catch {
            log.error("input.failed", .id(attempt), .code(error))
        }
    }

    public func attemptCancelled(attempt: UUID) {
        inputs.remove(attempt)
    }

    public func attemptFinished(_ record: AttemptRecord) {
        self.record(record, remote: RemoteSummary(record))
    }

    /// Nothing is left to do: `recordMeal` tied the attempt's row to its meal in its own write.
    public func mealRecorded(attempt: UUID) {}

    /// Makes what it can of the kept inputs found at launch, each once. `BundleStore.cleanUp` has run.
    /// Nothing is published here: the caller does so once, after this.
    public func recover(_ kept: [UUID]) async {
        for attempt in kept {
            await inBackground { await recover(attempt) }
        }
    }

    /// The table of the design's Kept input, by the attempt's log row and its last mark.
    private func recover(_ id: UUID) async {
        do {
            let state = try entries.entry(id)?.bundle
            guard await developerMode.isOn, state == .failed || state == nil && inputs.mark(of: id) != KeptInputs.ended else {
                inputs.remove(id)
                return
            }
            if state == .failed, bundleState() != .pending {
                try setBundle(bundleState(), id)
                inputs.remove(id)
                return
            }
            let attempt = try inputs.take(id)
            if state == nil, case .failed(let kind?, _) = attempt.outcome { log.info("attempt.interrupted", .id(id), .code(kind)) }
            let isWritten = state == nil ? await write(attempt, remote: nil, told: .now) : await writeBundle(attempt)
            if isWritten { log.info("bundle.recovered", .id(id)) }
        } catch {
            log.error("input.failed", .id(id), .code(error))
        }
    }

    /// Whether a bundle was written.
    private func write(_ attempt: AttemptRecord, remote: RemoteSummary?, told: ContinuousClock.Instant) async -> Bool {
        let id = attempt.input.attempt
        guard await developerMode.isOn else {
            inputs.remove(id)
            return false
        }
        let bundle = bundleState()
        do {
            try insert(EstimationLogEntry(attempt: attempt, remote: remote, bundle: bundle))
        } catch {
            log.error("log_entry.failed", .id(id), .code(error))
            return false
        }
        started(KeptInputs.ended, attempt: id)
        guard bundle == .pending else {
            inputs.remove(id)
            return false
        }
        log.info("bundle.started", .id(id), .ms(since: told))
        return await writeBundle(attempt)
    }

    /// The kept input stays where this fails, for the next launch.
    private func writeBundle(_ attempt: AttemptRecord) async -> Bool {
        let id = attempt.input.attempt
        do {
            let isWritten = try await bundles.write(attempt)
            inputs.remove(id)
            return isWritten
        } catch {
            log.error("bundle.failed", .id(id), .code(error))
            // Where this fails too, the row is still `pending` and the next launch makes it `failed`.
            try? setBundle(.failed, id)
            return false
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

    private func setBundle(_ state: BundleState, _ attempt: UUID) throws {
        try storage.database.write { try entries.setBundle(state, attempt: attempt, in: $0) }
    }

    /// Where the system does not say, the write is tried: one that does not fit fails by itself.
    static func freeBytes(at folder: URL) -> Int64 {
        var folder = folder
        folder.removeAllCachedResourceValues()
        return (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
    }
}
