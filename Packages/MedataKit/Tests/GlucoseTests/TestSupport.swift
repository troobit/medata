import Foundation
import Platform
import Synchronization
import Testing
@testable import Glucose

/// Waits until `condition` holds, for up to five seconds.
func eventually(
    _ condition: @escaping () async throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    for _ in 0..<500 {
        if try await condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("the condition never held", sourceLocation: sourceLocation)
}

/// Long enough for something that should not happen to have happened.
func settle() async throws {
    try await Task.sleep(for: .milliseconds(100))
}

/// Credentials held in memory: the Keychain needs the app's entitlements.
final class MemoryCredentials: CredentialStore {
    private let secrets = Mutex<[CredentialKey: String]>([:])
    private let failing = Mutex(false)

    /// Makes every `get` throw, as the Keychain does before the first unlock.
    var unreadable: Bool {
        get { failing.withLock { $0 } }
        set { failing.withLock { $0 = newValue } }
    }

    func set(_ secret: String, for key: CredentialKey) throws {
        secrets.withLock { $0[key] = secret }
    }

    func get(_ key: CredentialKey) throws -> String? {
        if unreadable { throw CocoaError(.fileReadNoPermission) }
        return secrets.withLock { $0[key] }
    }

    func delete(_ key: CredentialKey) throws {
        secrets.withLock { $0[key] = nil }
    }
}

extension MemoryCredentials {
    func pairing() throws -> SensorPairing? {
        try get(.sensorPairing).map { try JSONDecoder().decode(SensorPairing.self, from: Data($0.utf8)) }
    }
}

/// A clock a test moves, starting at `base`.
final class TestClock: Sendable {
    private let time = Mutex(base)

    var now: Date { time.withLock { $0 } }

    func advance(_ seconds: TimeInterval) {
        time.withLock { $0 += seconds }
    }
}
