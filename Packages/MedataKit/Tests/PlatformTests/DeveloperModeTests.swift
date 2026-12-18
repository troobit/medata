import Foundation
import Observation
import Synchronization
import Testing
@testable import Platform

/// The developer mode switch and its collectors (platform 4.4, 4.7, 4.8).
final class DeveloperModeTests {
    private let suite = "DeveloperModeTests-\(UUID())"
    private let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
    }

    @Test @MainActor func isOffByDefault() {
        #expect(!DeveloperMode(defaults: defaults).isOn)
    }

    @Test @MainActor func theValuePersistsUnderTheDeveloperModeKey() {
        DeveloperMode(defaults: defaults).isOn = true
        #expect(defaults.bool(forKey: "developerMode"))
        #expect(DeveloperMode(defaults: defaults).isOn)
    }

    @Test @MainActor func isOnIsReadFromTheDefaultsEachTime() {
        let mode = DeveloperMode(defaults: defaults)
        defaults.set(true, forKey: "developerMode")
        #expect(mode.isOn)
        defaults.set(false, forKey: "developerMode")
        #expect(!mode.isOn)
    }

    @Test @MainActor func aChangeToTheSwitchIsObserved() {
        let mode = DeveloperMode(defaults: defaults)
        let changed = Mutex(false)
        withObservationTracking { _ = mode.isOn } onChange: { changed.withLock { $0 = true } }
        mode.isOn = true
        #expect(changed.withLock { $0 })
    }

    @Test(arguments: [false, true]) @MainActor
    func sizeAndDeletionReachEveryCollector(isOn: Bool) throws {
        let mode = DeveloperMode(defaults: defaults)
        mode.isOn = isOn
        let collectors = [SpyCollector(bytes: 100), SpyCollector(bytes: 23)]
        collectors.forEach(mode.register)
        let meal = UUID()

        #expect(mode.collectedBytes() == 123)
        try mode.deleteCollected(meal: meal)
        try mode.deleteCollected()
        for collector in collectors {
            #expect(collector.calls == ["bytes", "delete \(meal)", "deleteAll"])
        }
    }

    @Test @MainActor func aCollectorThatThrowsDoesNotStopTheOthers() {
        let mode = DeveloperMode(defaults: defaults)
        let failing = SpyCollector(bytes: 0, fails: true)
        let other = SpyCollector(bytes: 0)
        mode.register(failing)
        mode.register(other)
        let meal = UUID()

        #expect(throws: SpyCollector.Failure.self) { try mode.deleteCollected(meal: meal) }
        #expect(throws: SpyCollector.Failure.self) { try mode.deleteCollected() }
        #expect(other.calls == ["delete \(meal)", "deleteAll"])
    }

    @Test @MainActor func turningTheSwitchOffCallsNoCollector() {
        let mode = DeveloperMode(defaults: defaults)
        let collector = SpyCollector(bytes: 10)
        mode.register(collector)
        mode.isOn = true
        mode.isOn = false
        #expect(collector.calls.isEmpty)
    }
}

/// Records each call a `DeveloperMode` makes to it.
private final class SpyCollector: DeveloperCollector {
    struct Failure: Error {}

    private let bytes: Int64
    private let fails: Bool
    private let recorded = Mutex<[String]>([])

    init(bytes: Int64, fails: Bool = false) {
        self.bytes = bytes
        self.fails = fails
    }

    var calls: [String] { recorded.withLock { $0 } }

    func collectedBytes() -> Int64 {
        recorded.withLock { $0.append("bytes") }
        return bytes
    }

    func delete(meal: UUID) throws {
        recorded.withLock { $0.append("delete \(meal)") }
        if fails { throw Failure() }
    }

    func deleteAll() throws {
        recorded.withLock { $0.append("deleteAll") }
        if fails { throw Failure() }
    }
}
