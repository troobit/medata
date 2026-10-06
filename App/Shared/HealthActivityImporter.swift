import Foundation
import HealthKit
import Observation
import Persistence

/// Completed Apple Health workouts feed the same event log as manual activity.
/// One foreground query, stable workout UUIDs, and no second activity database.
@Observable
@MainActor
final class HealthActivityImporter {
    private(set) var isEnabled: Bool
    private(set) var isBusy = false
    private(set) var status = ""
    private let store: any PersistenceStore
    private let healthStore = HKHealthStore()
    private let defaults: UserDefaults
    private var generation = 0
    private static let enabledKey = "medata.activity.healthkit.enabled"

    init(store: any PersistenceStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: Self.enabledKey)
    }

    func connect() async {
        guard !isBusy else { return }
        guard HKHealthStore.isHealthDataAvailable() else {
            status = "Apple Health is unavailable on this device"
            return
        }
        isBusy = true
        let token = generation
        do {
            try await healthStore.requestAuthorization(toShare: [], read: [HKObjectType.workoutType()])
            guard token == generation else { isBusy = false; return }
            isEnabled = true
            defaults.set(true, forKey: Self.enabledKey)
        } catch {
            status = error.localizedDescription
        }
        isBusy = false
        await catchUp()
    }

    func disconnect() {
        generation += 1
        isEnabled = false
        defaults.set(false, forKey: Self.enabledKey)
        status = "Import stopped; recorded workouts are kept"
    }

    func catchUp() async {
        guard isEnabled, !isBusy, HKHealthStore.isHealthDataAvailable() else { return }
        isBusy = true
        defer { isBusy = false }
        let token = generation
        let now = Date()
        let since = now.addingTimeInterval(-7 * 24 * 60 * 60)
        do {
            let workouts = try await query(since: since, until: now)
            guard token == generation, !Task.isCancelled else { return }
            let existing = try await store.events(in: since...now, type: EventType.activity)
            var recorded = Set(existing.map(\.id))
            var imported = 0
            for workout in workouts where workout.endDate <= now {
                guard token == generation, !Task.isCancelled else { return }
                guard !recorded.contains(workout.uuid) else { continue }
                try await store.saveActivity(ActivityEvent(
                    id: workout.uuid, timestamp: workout.startDate,
                    kind: Self.kind(workout.workoutActivityType),
                    durationMinutes: workout.duration / 60, provenance: .healthkit,
                    note: "Apple Health: \(workout.sourceRevision.source.name)"))
                recorded.insert(workout.uuid)
                imported += 1
            }
            status = workouts.isEmpty ? "No workouts available in the last 7 days"
                : "\(workouts.count) workouts available · \(imported) imported"
        } catch {
            guard token == generation else { return }
            status = "Import failed: \(error.localizedDescription)"
        }
    }

    private func query(since: Date, until: Date) async throws -> [HKWorkout] {
        let predicate = HKQuery.predicateForSamples(withStart: since, end: until, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(), predicate: predicate,
                limit: HKObjectQueryNoLimit, sortDescriptors: nil
            ) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: (samples as? [HKWorkout]) ?? []) }
            }
            healthStore.execute(query)
        }
    }

    private static func kind(_ type: HKWorkoutActivityType) -> ActivityKind {
        switch type {
        case .swimming: .swim
        case .cycling: .cycle
        case .running: .run
        case .walking: .walk
        case .traditionalStrengthTraining, .functionalStrengthTraining: .gym
        default: .other
        }
    }
}
