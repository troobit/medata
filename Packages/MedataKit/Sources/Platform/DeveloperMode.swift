import Foundation
import Observation

/// The Developer mode switch and what reaches the tools behind it (platform 4.4–4.9).
///
/// Every developer item reads `isOn` at the moment it would show or record (4.6). Turning the
/// switch off calls nothing, so what was collected is kept (4.7). Size and deletion reach every
/// collector whether the switch is on or off (4.8).
@MainActor @Observable public final class DeveloperMode {
    nonisolated static let key = "developerMode"

    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    @ObservationIgnored private nonisolated(unsafe) let defaults: UserDefaults
    @ObservationIgnored private var collectors: [any DeveloperCollector] = []

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Stored under `developerMode` in `defaults`, off when absent. Read from `defaults` each
    /// time; nothing caches it.
    public var isOn: Bool {
        get {
            access(keyPath: \.isOn)
            return defaults.bool(forKey: Self.key)
        }
        set {
            withMutation(keyPath: \.isOn) { defaults.set(newValue, forKey: Self.key) }
        }
    }

    /// Gives the switch as it is when called, for a store that is asked off the main actor.
    public nonisolated var reader: @Sendable () -> Bool {
        nonisolated(unsafe) let defaults = defaults
        return { defaults.bool(forKey: Self.key) }
    }

    public func register(_ collector: any DeveloperCollector) {
        collectors.append(collector)
    }

    /// The size of everything the collectors hold.
    public func collectedBytes() -> Int64 {
        collectors.reduce(0) { $0 + $1.collectedBytes() }
    }

    /// Deletes everything every collector holds.
    public func deleteCollected() throws {
        try eachCollector { try $0.deleteAll() }
    }

    /// Deletes what every collector holds about the meal; called when the meal is deleted.
    public func deleteCollected(meal: UUID) throws {
        try eachCollector { try $0.delete(meal: meal) }
    }

    /// Runs `body` on every collector, even after one throws, then throws the first error.
    private func eachCollector(_ body: (any DeveloperCollector) throws -> Void) throws {
        var firstError: (any Error)?
        for collector in collectors {
            do {
                try body(collector)
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError { throw firstError }
    }
}

/// Something developer mode collects, stored under `developer/`. Owned by training and
/// estimation. A collector only reads what the code it observes produces: nothing here hands a
/// value back to that code, so developer mode cannot change an estimate (4.9).
public protocol DeveloperCollector: Sendable {
    func collectedBytes() -> Int64
    /// Called when a meal is deleted.
    func delete(meal: UUID) throws
    func deleteAll() throws
}
