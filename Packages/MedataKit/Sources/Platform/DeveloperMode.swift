import Foundation
import Observation

/// Something that stores what developer mode collects, under `Application Support/Medata/developer/`.
/// It is only ever asked for its size and told to delete: it has no way to hand a value back
/// to the code it observes (platform 4.9).
public protocol DeveloperCollector: Sendable {
    func collectedBytes() -> Int64
    /// Called when a meal is deleted.
    func delete(meal: UUID) throws
    func deleteAll() throws
}

/// The Developer mode switch and the collectors behind it (platform 4.4–4.8).
@MainActor @Observable public final class DeveloperMode {
    private static let key = "developerMode"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var collectors: [any DeveloperCollector] = []

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Off by default. Read from `UserDefaults` each time, so nothing holds an old value.
    /// Turning it off calls no collector: what was collected is kept.
    public var isOn: Bool {
        get {
            access(keyPath: \.isOn)
            return defaults.bool(forKey: Self.key)
        }
        set {
            withMutation(keyPath: \.isOn) { defaults.set(newValue, forKey: Self.key) }
        }
    }

    public func register(_ collector: any DeveloperCollector) {
        collectors.append(collector)
    }

    // The three below work with the switch on or off.

    public func collectedBytes() -> Int64 {
        collectors.reduce(0) { $0 + $1.collectedBytes() }
    }

    public func deleteCollected() throws {
        try reachAll { try $0.deleteAll() }
    }

    public func deleteCollected(meal: UUID) throws {
        try reachAll { try $0.delete(meal: meal) }
    }

    /// Every collector is called even when one throws; the first error is thrown afterwards.
    private func reachAll(_ delete: (any DeveloperCollector) throws -> Void) throws {
        var firstError: (any Error)?
        for collector in collectors {
            do { try delete(collector) } catch { firstError = firstError ?? error }
        }
        if let firstError { throw firstError }
    }
}
