import Foundation
import Synchronization
import Testing
@testable import Platform

/// Counts what it is asked, and reports a fixed size.
private final class Collector: DeveloperCollector {
    struct Calls: Equatable {
        var bytes = 0
        var deletedMeals: [UUID] = []
        var deleteAll = 0
    }

    let size: Int64
    let calls = Mutex(Calls())

    init(size: Int64) { self.size = size }

    func collectedBytes() -> Int64 {
        calls.withLock { $0.bytes += 1 }
        return size
    }

    func delete(meal: UUID) throws { calls.withLock { $0.deletedMeals.append(meal) } }
    func deleteAll() throws { calls.withLock { $0.deleteAll += 1 } }
}

/// Defaults no other test or run has written to.
private func freshDefaults() -> (defaults: UserDefaults, suite: String) {
    let suite = "MedataTests-\(UUID().uuidString)"
    return (UserDefaults(suiteName: suite)!, suite)
}

@MainActor @Test func offByDefault() {
    #expect(DeveloperMode(defaults: freshDefaults().defaults).isOn == false)
}

@MainActor @Test func valuePersistsUnderTheDeveloperModeKey() {
    let (defaults, _) = freshDefaults()

    DeveloperMode(defaults: defaults).isOn = true

    #expect(defaults.bool(forKey: "developerMode"))
    #expect(DeveloperMode(defaults: defaults).isOn)
}

@MainActor @Test func isOnIsReadFromDefaultsEachTime() {
    let (defaults, _) = freshDefaults()
    let mode = DeveloperMode(defaults: defaults)

    defaults.set(true, forKey: "developerMode")

    #expect(mode.isOn)
}

@MainActor @Test(arguments: [false, true])
func sizeAndDeletionReachEveryCollector(isOn: Bool) throws {
    let mode = DeveloperMode(defaults: freshDefaults().defaults)
    let collectors = [Collector(size: 10), Collector(size: 32)]
    collectors.forEach(mode.register)
    mode.isOn = isOn
    let meal = UUID()

    #expect(mode.collectedBytes() == 42)
    try mode.deleteCollected(meal: meal)
    try mode.deleteCollected()

    for collector in collectors {
        #expect(collector.calls.withLock { $0 } == .init(bytes: 1, deletedMeals: [meal], deleteAll: 1))
    }
}

@MainActor @Test func turningTheSwitchOffCallsNoCollector() {
    let mode = DeveloperMode(defaults: freshDefaults().defaults)
    let collector = Collector(size: 10)
    mode.register(collector)
    mode.isOn = true

    mode.isOn = false

    #expect(collector.calls.withLock { $0 } == .init())
}

@Test func developerDirectoryIsExcludedFromBackupOnceCreated() throws {
    let directory = temporaryDirectory()
    _ = try Storage(directory: directory, schema: [])

    let developer = directory.appending(path: "developer")
    #expect(try developer.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
}
