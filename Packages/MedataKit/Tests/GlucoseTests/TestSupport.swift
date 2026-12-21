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

/// The lines written through `log`, in order, as well as to the system log (glucose task 19).
final class LogLines: Sendable {
    private let recorded = Mutex<[(level: Log.Level, line: String)]>([])

    /// A `glucose` log whose lines are kept here.
    var log: Log {
        Log(category: "glucose") { level, line in
            self.recorded.withLock { $0.append((level, line)) }
        }
    }

    /// Every line, at any level.
    var all: [String] {
        recorded.withLock { $0.map(\.line) }
    }

    /// The lines of `event` written at `info`, in order.
    func info(_ event: String) -> [String] {
        recorded.withLock { $0 }
            .filter { $0.level == .info && ($0.line == "event=\(event)" || $0.line.hasPrefix("event=\(event) ")) }
            .map(\.line)
    }

    /// Records an issue for each line that holds anything but an event and `count`, `ms`, `flag` and
    /// `code` fields: such a line can carry no reading, no time of a reading and no account detail
    /// (platform 2.5).
    func expectFieldsOnly(sourceLocation: SourceLocation = #_sourceLocation) {
        for line in all {
            let fieldsOnly = line.wholeMatch(of: #/event=[a-z_]+( (count|ms)=-?[0-9]+| flag=(true|false)| code=[A-Za-z0-9_.]+)*/#) != nil
            #expect(fieldsOnly, "\(line)", sourceLocation: sourceLocation)
        }
    }
}
