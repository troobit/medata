import Foundation
#if os(iOS)
import HealthKit
#endif

/// One blood glucose sample as Apple Health holds it.
public struct HealthSample: Sendable, Equatable {
    public let id: UUID
    /// The sample's start date, which is the reading's time (glucose 1.1).
    public let start: Date
    /// As HealthKit converts it; not yet rounded.
    public let mmol: Double
    /// The app or device that wrote it: the bundle identifier and the name of its source (4.5).
    public let writerBundleID: String
    public let writerName: String

    public init(id: UUID, start: Date, mmol: Double, writerBundleID: String, writerName: String) {
        self.id = id
        self.start = start
        self.mmol = mmol
        self.writerBundleID = writerBundleID
        self.writerName = writerName
    }
}

/// What one anchored query returned: the samples added since the anchor it was given, and the
/// anchor that follows them. Deleted objects are not carried (glucose design, Apple Health).
public struct HealthRead: Sendable {
    public let samples: [HealthSample]
    public let anchor: Data?

    public init(samples: [HealthSample], anchor: Data?) {
        self.samples = samples
        self.anchor = anchor
    }
}

/// The observer query says there may be new samples. `completed` is HealthKit's completion
/// handler, called once the samples have been dealt with.
public struct HealthUpdate: Sendable {
    public let completed: @Sendable () -> Void

    public init(completed: @escaping @Sendable () -> Void) {
        self.completed = completed
    }
}

public enum HealthStoreError: Error, Sendable {
    /// The phone is locked and HealthKit's data cannot be read (4.3).
    case inaccessible
}

/// The four HealthKit calls Medata uses, all for blood glucose, so that `AppleHealthSource`
/// builds and is tested on the Mac.
public protocol HealthStore: Sendable {
    /// Asks for read access and shares nothing (4.1).
    func requestReadAuthorisation() async throws
    /// Background delivery at the `immediate` frequency, or none (4.2).
    func setBackgroundDelivery(_ enabled: Bool) async throws
    /// Runs an observer query until the stream is dropped.
    func observe() -> AsyncStream<HealthUpdate>
    /// Runs an anchored query: the samples added after `anchor`, or with no anchor every sample
    /// starting at or after `since`. Throws `HealthStoreError.inaccessible` while the phone is locked.
    func read(anchor: Data?, since: Date?) async throws -> HealthRead
}

#if os(iOS)
/// `HealthStore` over `HKHealthStore`. The only code that imports HealthKit.
public struct HealthKitStore: HealthStore {
    private let store = HKHealthStore()
    private let glucose = HKQuantityType(.bloodGlucose)
    private static let mmolPerLitre = HKUnit.moleUnit(with: .milli, molarMass: HKUnitMolarMassBloodGlucose).unitDivided(by: .liter())

    public init() {}

    public func requestReadAuthorisation() async throws {
        try await store.requestAuthorization(toShare: [], read: [glucose])
    }

    public func setBackgroundDelivery(_ enabled: Bool) async throws {
        if enabled {
            try await store.enableBackgroundDelivery(for: glucose, frequency: .immediate)
        } else {
            try await store.disableBackgroundDelivery(for: glucose)
        }
    }

    public func observe() -> AsyncStream<HealthUpdate> {
        AsyncStream { continuation in
            let query = HKObserverQuery(sampleType: glucose, predicate: nil) { _, completed, error in
                // A failed query has nothing to read; HealthKit is still told the update was handled.
                guard error == nil else { return completed() }
                // HealthKit's completion handler is not declared `Sendable`; it may be called from any thread.
                nonisolated(unsafe) let completed = completed
                continuation.yield(HealthUpdate { completed() })
            }
            store.execute(query)
            continuation.onTermination = { [store] _ in store.stop(query) }
        }
    }

    public func read(anchor: Data?, since: Date?) async throws -> HealthRead {
        let from = try anchor.map { try NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
        let predicate = since.map { HKQuery.predicateForSamples(withStart: $0, end: nil, options: .strictStartDate) }
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKAnchoredObjectQuery(type: glucose, predicate: predicate, anchor: from ?? nil, limit: HKObjectQueryNoLimit) { _, samples, _, newAnchor, error in
                if let error {
                    let locked = (error as? HKError)?.code == .errorDatabaseInaccessible
                    continuation.resume(throwing: locked ? HealthStoreError.inaccessible : error)
                    return
                }
                let read = (samples ?? []).compactMap { $0 as? HKQuantitySample }.map { sample in
                    HealthSample(
                        id: sample.uuid, start: sample.startDate, mmol: sample.quantity.doubleValue(for: Self.mmolPerLitre),
                        writerBundleID: sample.sourceRevision.source.bundleIdentifier, writerName: sample.sourceRevision.source.name
                    )
                }
                let anchor = newAnchor.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
                continuation.resume(returning: HealthRead(samples: read, anchor: anchor))
            }
            store.execute(query)
        }
    }
}
#endif
