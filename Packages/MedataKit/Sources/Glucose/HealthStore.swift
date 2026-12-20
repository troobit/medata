import Foundation

/// The four HealthKit calls the Apple Health source uses (glucose design, Apple Health), so the
/// source builds and tests on macOS. Its conformer, `HealthKitStore`, is the only code that
/// imports HealthKit.
public protocol HealthStore: Sendable {
    /// Asks for read access to blood glucose, sharing nothing (4.1).
    func requestReadAuthorization() async throws
    /// Turns background delivery of blood glucose on, at `immediate` frequency, or off (4.2).
    func setBackgroundDelivery(_ enabled: Bool) async throws
    /// Runs an observer query on blood glucose until it is stopped. `update` is called each time
    /// samples are added, with a completion handler to call once they are handled.
    func observe(_ update: @escaping @Sendable (_ completion: @escaping @Sendable () -> Void) -> Void) -> any HealthObservation
    /// The blood glucose samples added since `anchor`; with no anchor, those starting at or after
    /// `start`. Throws `HealthStoreError.databaseInaccessible` while the phone is locked.
    func samples(after anchor: Data?, startingFrom start: Date?) async throws -> HealthBatch
}

/// A running observer query.
public protocol HealthObservation: Sendable {
    func stop()
}

/// One blood glucose sample as Apple Health holds it.
public struct HealthSample: Sendable, Equatable {
    public let id: UUID
    public let start: Date
    /// HealthKit's own value in mmol/L, not rounded.
    public let mmol: Double
    /// The app or device that wrote it: `sourceRevision.source`.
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

/// What one anchored query returns.
public struct HealthBatch: Sendable {
    public let samples: [HealthSample]
    /// Samples removed from Apple Health; the source ignores them (glucose non-goals).
    public let deleted: [UUID]
    /// The anchor that follows this batch.
    public let anchor: Data

    public init(samples: [HealthSample], deleted: [UUID], anchor: Data) {
        self.samples = samples
        self.deleted = deleted
        self.anchor = anchor
    }
}

public enum HealthStoreError: Error, Equatable {
    /// The phone is locked and Apple Health cannot be read (4.3).
    case databaseInaccessible
}

#if os(iOS)
import HealthKit

/// `HealthStore` over one `HKHealthStore`.
public struct HealthKitStore: HealthStore {
    private let store = HKHealthStore()

    public init() {}

    private static var bloodGlucose: HKQuantityType {
        HKQuantityType(.bloodGlucose)
    }

    private static var mmolPerLitre: HKUnit {
        .moleUnit(with: .milli, molarMass: HKUnitMolarMassBloodGlucose).unitDivided(by: .liter())
    }

    public func requestReadAuthorization() async throws {
        try await store.requestAuthorization(toShare: [], read: [Self.bloodGlucose])
    }

    public func setBackgroundDelivery(_ enabled: Bool) async throws {
        if enabled {
            try await store.enableBackgroundDelivery(for: Self.bloodGlucose, frequency: .immediate)
        } else {
            try await store.disableBackgroundDelivery(for: Self.bloodGlucose)
        }
    }

    public func observe(_ update: @escaping @Sendable (_ completion: @escaping @Sendable () -> Void) -> Void) -> any HealthObservation {
        let query = HKObserverQuery(sampleType: Self.bloodGlucose, predicate: nil) { _, completion, _ in
            // Not declared `Sendable`; HealthKit allows it to be called from any thread.
            nonisolated(unsafe) let completion = completion
            update { completion() }
        }
        store.execute(query)
        return Observer(store: store, query: query)
    }

    public func samples(after anchor: Data?, startingFrom start: Date?) async throws -> HealthBatch {
        let previous = try anchor.flatMap { try NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
        let predicate = start.map { HKQuery.predicateForSamples(withStart: $0, end: nil, options: .strictStartDate) }
        let query = HKAnchoredObjectQueryDescriptor(
            predicates: [.quantitySample(type: Self.bloodGlucose, predicate: predicate)], anchor: previous
        )
        let result: HKAnchoredObjectQueryDescriptor<HKQuantitySample>.Result
        do {
            result = try await query.result(for: store)
        } catch let error as HKError where error.code == .errorDatabaseInaccessible {
            throw HealthStoreError.databaseInaccessible
        }
        let samples = result.addedSamples.map { sample in
            HealthSample(
                id: sample.uuid, start: sample.startDate, mmol: sample.quantity.doubleValue(for: Self.mmolPerLitre),
                writerBundleID: sample.sourceRevision.source.bundleIdentifier, writerName: sample.sourceRevision.source.name
            )
        }
        return HealthBatch(
            samples: samples, deleted: result.deletedObjects.map(\.uuid),
            anchor: try NSKeyedArchiver.archivedData(withRootObject: result.newAnchor, requiringSecureCoding: true)
        )
    }

    /// `@unchecked Sendable`: `HKHealthStore.stop` may be called from any thread, and the query is
    /// only passed to it.
    private final class Observer: HealthObservation, @unchecked Sendable {
        private let store: HKHealthStore
        private let query: HKObserverQuery

        init(store: HKHealthStore, query: HKObserverQuery) {
            self.store = store
            self.query = query
        }

        func stop() {
            store.stop(query)
        }
    }
}
#endif
