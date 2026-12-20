#if DEBUG
import Foundation
import Glucose
import LibreLinkUp
import Platform
import Synchronization
import WidgetShared

/// The three glucose sources over fakes, for the UI tests of Glucose settings: a Debug build given
/// `MEDATA_FAKE_SOURCES` builds these in place of the real ones. Credentials are held in memory
/// and the shared files under the data directory, so nothing a test does reaches the Keychain,
/// the widgets or the network.
enum DebugSources {
    static var isOn: Bool {
        ProcessInfo.processInfo.environment["MEDATA_FAKE_SOURCES"] != nil
    }

    static func make(ingestor: GlucoseIngestor, container: URL, service: GlucoseService) -> GlucoseSources {
        let credentials = MemoryCredentials()
        return GlucoseSources(
            appleHealth: AppleHealthSource(store: FakeHealthStore(), ingestor: ingestor),
            libreLinkUp: LibreLinkUpSource(
                client: LibreLinkUpClient(transport: FakeLibreLinkUp()), directory: container, ingestor: ingestor,
                scheduler: NoRefreshScheduler(), credentials: credentials
            ),
            sensor: SensorSource(link: FakeSensorLink(), decoder: FakeSensorDecoder(), ingestor: ingestor, credentials: credentials),
            ingestor: ingestor, service: service
        )
    }
}

/// Credentials kept in memory for the launch.
private nonisolated final class MemoryCredentials: CredentialStore {
    private let secrets = Mutex<[CredentialKey: String]>([:])

    func set(_ secret: String, for key: CredentialKey) throws {
        secrets.withLock { $0[key] = secret }
    }

    func get(_ key: CredentialKey) throws -> String? {
        secrets.withLock { $0[key] }
    }

    func delete(_ key: CredentialKey) throws {
        _ = secrets.withLock { $0.removeValue(forKey: key) }
    }
}

private nonisolated struct NoRefreshScheduler: RefreshScheduler {
    func schedule(earliest: Date) {}
    func cancel() {}
}

// MARK: Apple Health

/// Finds no sample at its first read. Its observer fires 3 seconds after it starts, and the read
/// that follows finds one sample from the writer `Meter`; later reads find nothing new.
private nonisolated struct FakeHealthStore: HealthStore {
    func requestReadAuthorization() async throws {}

    func setBackgroundDelivery(_ enabled: Bool) async throws {}

    func observe(_ update: @escaping @Sendable (_ completion: @escaping @Sendable () -> Void) -> Void) -> any HealthObservation {
        let task = Task {
            try await Task.sleep(for: .seconds(3))
            update {}
        }
        return FakeObservation(task: task)
    }

    func samples(after anchor: Data?, startingFrom start: Date?) async throws -> HealthBatch {
        guard anchor == Data([0]) else {
            return HealthBatch(samples: [], deleted: [], anchor: anchor ?? Data([0]))
        }
        let sample = HealthSample(
            id: UUID(), start: .now.addingTimeInterval(-60), mmol: 6.4, writerBundleID: "com.example.meter", writerName: "Meter"
        )
        return HealthBatch(samples: [sample], deleted: [], anchor: Data([1]))
    }
}

private nonisolated struct FakeObservation: HealthObservation {
    let task: Task<Void, any Error>

    func stop() {
        task.cancel()
    }
}

// MARK: LibreLinkUp

/// LibreLinkUp's three requests. The account is the part of the email before `@`: `noone`
/// follows no one, `several` two people, any other one person; `broken`'s readings do not decode.
/// The readings are three, at 10, 5 and 1 minutes before the request.
private nonisolated struct FakeLibreLinkUp: LibreLinkUpTransport {
    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try require(request.url)
        let account = request.value(forHTTPHeaderField: "Authorization")?.replacing("Bearer ", with: "") ?? ""
        let body: String
        switch url.lastPathComponent {
        case "login":
            let email = (try? JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data()))?["email"] ?? ""
            let name = email.split(separator: "@").first.map(String.init) ?? ""
            body = #"{"status":0,"data":{"user":{"id":"\#(name)"},"authTicket":{"token":"\#(name)","expires":4102444800}}}"#
        case "connections":
            let count = account == "noone" ? 0 : account == "several" ? 2 : 1
            let people = (0..<count).map { #"{"patientId":"patient-\#($0)"}"# }
            body = #"{"status":0,"data":[\#(people.joined(separator: ","))]}"#
        default:
            body = account == "broken" ? #"{"status":0,"data":{"graphData":[{"FactoryTimestamp":"not a time"}]}}"# : Self.graph(now: .now)
        }
        return (Data(body.utf8), try require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)))
    }

    private static func graph(now: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "M/d/yyyy h:mm:ss a"
        func entry(_ minutes: Double, _ mgPerDl: Int) -> String {
            #"{"FactoryTimestamp":"\#(format.string(from: now.addingTimeInterval(-minutes * 60)))","ValueInMgPerDl":\#(mgPerDl)}"#
        }
        return #"{"status":0,"data":{"connection":{"glucoseMeasurement":\#(entry(1, 112))},"graphData":[\#(entry(10, 108)),\#(entry(5, 110))]}}"#
    }
}

private nonisolated struct MissingValue: Error {}

private nonisolated func require<Value>(_ value: Value?) throws -> Value {
    guard let value else { throw MissingValue() }
    return value
}

// MARK: Sensor

/// Finds `ABBOTT Fake 1` and then `ABBOTT Fake 2`, a second apart. Any sensor connects a second
/// after it is asked to, with Bluetooth on, and stays connected.
private nonisolated struct FakeSensorLink: SensorLink {
    private static let found = [
        FoundSensor(id: UUID(uuidString: "00000000-0000-0000-0000-00000000F001") ?? UUID(), name: "ABBOTT Fake 1"),
        FoundSensor(id: UUID(uuidString: "00000000-0000-0000-0000-00000000F002") ?? UUID(), name: "ABBOTT Fake 2"),
    ]

    func search() -> AsyncStream<FoundSensor> {
        AsyncStream { continuation in
            let task = Task {
                for sensor in Self.found {
                    try await Task.sleep(for: .seconds(1))
                    continuation.yield(sensor)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func connect(_ id: UUID) -> AsyncStream<LinkEvent> {
        AsyncStream { continuation in
            continuation.yield(.bluetooth(.poweredOn))
            let task = Task {
                try await Task.sleep(for: .seconds(1))
                continuation.yield(.connected(FakeChannel()))
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

private nonisolated struct FakeChannel: SensorChannel {
    func write(_ data: Data, to characteristic: String) async throws {}

    func notifications(from characteristic: String) -> AsyncStream<Data> {
        AsyncStream { _ in }
    }
}

/// Each session gives one reading, timed 2 minutes 50 seconds earlier, and nothing more: the
/// sensor shows `Connected`, then `No signal` some 10 seconds later.
private nonisolated struct FakeSensorDecoder: SensorDecoder {
    func session(on channel: any SensorChannel, pairing: SensorPairing, since: Date?) -> AsyncThrowingStream<SensorEvent, any Error> {
        AsyncThrowingStream { continuation in
            let reading = GlucosePoint(time: .now.addingTimeInterval(-170), mmol: 6.1, provenance: .cgm, seq: nil)
            continuation.yield(.readings([reading]))
        }
    }
}
#endif
