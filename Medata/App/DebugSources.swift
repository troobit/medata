#if DEBUG
import Dosing
import Foundation
import Glucose
import LibreLinkUp
import Navigation
import Platform
import Synchronization
import UserNotifications
import WidgetShared

/// Stand-ins for Apple Health, LibreLinkUp and Bluetooth that a Debug build uses when
/// `MEDATA_FAKE_SOURCES` is set, so the UI tests can connect, pair and watch a source's state
/// with no account, sensor or permission. The value is a comma-separated list of options:
/// `health-empty` (Apple Health holds no samples) and `bluetooth-denied`. Anything else, as `1`,
/// asks for the fakes as they are. `MedataUITests/GlucoseSettingsTests` says what each fake answers.
nonisolated struct DebugSources {
    let health: any HealthStore
    let client: LibreLinkUpClient
    let link: any SensorLink
    let decoder: any SensorDecoder
    let credentials: any CredentialStore

    /// Nil unless the launch asked for the fakes.
    init?() {
        guard let value = ProcessInfo.processInfo.environment["MEDATA_FAKE_SOURCES"] else { return nil }
        let options = Set(value.split(separator: ",").map(String.init))
        health = Health(empty: options.contains("health-empty"))
        client = LibreLinkUpClient(transport: Transport())
        link = Link(denied: options.contains("bluetooth-denied"))
        decoder = Decoder()
        credentials = MemoryCredentials()
    }

    /// Stores the settings `MEDATA_GLUCOSE_SETTINGS`, `MEDATA_INSULIN_SETTINGS` and `MEDATA_VOICE_SETTINGS` and the
    /// scheduled doses `MEDATA_SCHEDULES` give as JSON, so a UI test can start at a bound without stepping to it,
    /// with a ratio, or with a dose due.
    static func storeSettingsIfAsked() {
        let environment = ProcessInfo.processInfo.environment
        if let json = environment["MEDATA_GLUCOSE_SETTINGS"], let settings = try? JSONDecoder().decode(GlucoseSettings.self, from: Data(json.utf8)) {
            settings.save(to: .standard)
        }
        if let json = environment["MEDATA_INSULIN_SETTINGS"] {
            // The text as `InsulinSettingsStore` keeps it.
            UserDefaults.standard.set(json, forKey: "dosing.settings")
        }
        if let json = environment["MEDATA_SCHEDULES"] {
            UserDefaults.standard.set(json, forKey: "dosing.schedules")
        }
        if let json = environment["MEDATA_VOICE_SETTINGS"] {
            // The text as `VoiceSettings.Store` keeps it.
            UserDefaults.standard.set(json, forKey: "voice.settings")
        }
    }

    /// The clock `MEDATA_NOW` asks for: it starts at that local time, as `2026-08-25T17:30`, and runs on.
    static func clockIfAsked() -> (@Sendable () -> Date)? {
        let format = Date.ISO8601FormatStyle(timeZone: .current).year().month().day().time(includingFractionalSeconds: false)
        guard let text = ProcessInfo.processInfo.environment["MEDATA_NOW"], let start = try? format.parse("\(text):00") else { return nil }
        let ahead = start.timeIntervalSince(.now)
        return { .now + ahead }
    }

    /// A notification centre whose user refuses, so a UI test meets no request of the system's.
    /// `MEDATA_NOTIFICATIONS` is `denied`, or `ask` where they have not been asked yet.
    static func notificationsIfAsked() -> (any NotificationCentre)? {
        ProcessInfo.processInfo.environment["MEDATA_NOTIFICATIONS"].map { RefusingNotifications(asked: $0 != "ask") }
    }

    /// Opens the insulin sheet as `Adjust` does for the scheduled dose that is due, where `MEDATA_ADJUST` is set.
    @MainActor
    static func adjustIfAsked(_ schedules: ScheduledDoseStore, now: Date, prefill: EntryPrefill, router: AppRouter) {
        guard ProcessInfo.processInfo.environment["MEDATA_ADJUST"] != nil,
              let due = schedules.all().lazy.compactMap({ ScheduleClock.outstanding($0, now: now, zone: .current) }).first
        else { return }
        prefill.open(.adjust(due), through: router)
    }

    /// Holds no notification and delivers none.
    private nonisolated final class RefusingNotifications: NotificationCentre {
        private let asked: Mutex<Bool>

        init(asked: Bool) {
            self.asked = Mutex(asked)
        }

        func pendingNotificationRequests() async -> [UNNotificationRequest] { [] }
        func deliveredRequests() async -> [UNNotificationRequest] { [] }
        func add(_ request: UNNotificationRequest) async throws {}
        func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {}
        func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {}

        func authorizationStatus() async -> UNAuthorizationStatus {
            asked.withLock { $0 } ? .denied : .notDetermined
        }

        func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
            asked.withLock { $0 = true }
            return false
        }
    }

    /// Two samples at the first read, from two writers, and nothing after.
    private nonisolated struct Health: HealthStore {
        let empty: Bool

        func requestReadAuthorisation() async throws {}
        func setBackgroundDelivery(_ enabled: Bool) async throws {}

        func observe() -> AsyncStream<HealthUpdate> {
            // Never yields: nothing is added to this store while the app runs.
            AsyncStream { _ in }
        }

        func read(anchor: Data?, since: Date?) async throws -> HealthRead {
            guard anchor == nil, !empty else { return HealthRead(samples: [], anchor: Data([1])) }
            let samples = [
                HealthSample(id: UUID(), start: .now - 1800, mmol: 5.4, writerBundleID: "fake.meter", writerName: "Meter"),
                HealthSample(id: UUID(), start: .now - 2400, mmol: 6.1, writerBundleID: "fake.sensor", writerName: "Sensor app"),
            ]
            return HealthRead(samples: samples, anchor: Data([1]))
        }
    }

    /// Answers as LibreLinkUp does. The email signed in with is the token, so each later request
    /// says which account it is for.
    private nonisolated struct Transport: LibreLinkUpTransport {
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let path = request.url?.path() ?? ""
            let account = request.value(forHTTPHeaderField: "Authorization")?.replacing("Bearer ", with: "") ?? ""
            var status = 200
            let body: String
            if path.hasSuffix("auth/login") {
                let sent = request.httpBody.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
                let email = sent?["email"] ?? ""
                body = #"{ "status": 0, "data": { "user": { "id": "user" }, "authTicket": { "token": "\#(email)", "expires": 4000000000 } } }"#
            } else if path.hasSuffix("connections") {
                let people = account.hasPrefix("none@") ? 0 : account.hasPrefix("several@") ? 2 : 1
                let list = (0..<people).map { #"{ "patientId": "patient-\#($0)" }"# }.joined(separator: ",")
                body = #"{ "status": 0, "data": [\#(list)] }"#
            } else if account.hasPrefix("rate@") {
                (status, body) = (429, "")
            } else {
                let format = DateFormatter()
                format.locale = Locale(identifier: "en_US_POSIX")
                format.timeZone = TimeZone(identifier: "UTC")
                format.dateFormat = "M/d/yyyy h:mm:ss a"
                let entry = #"{ "FactoryTimestamp": "\#(format.string(from: .now - 120))", "ValueInMgPerDl": 104 }"#
                body = #"{ "status": 0, "data": { "connection": { "glucoseMeasurement": \#(entry) }, "graphData": [] } }"#
            }
            let url = request.url ?? URL(filePath: "/")
            guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
                throw URLError(.badServerResponse)
            }
            return (Data(body.utf8), response)
        }
    }

    /// A search finds two sensors a second apart; a connection opens after two seconds, or is
    /// refused for want of Bluetooth access.
    private nonisolated struct Link: SensorLink {
        let denied: Bool

        func search() -> AsyncStream<FoundSensor> {
            AsyncStream { continuation in
                let finding = Task {
                    for number in 1...2 {
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled else { return }
                        continuation.yield(FoundSensor(id: UUID(), name: "ABBOTT \(number)"))
                    }
                }
                continuation.onTermination = { _ in finding.cancel() }
            }
        }

        func connect(_ id: UUID) -> AsyncStream<LinkEvent> {
            AsyncStream { continuation in
                continuation.yield(.bluetooth(denied ? .unauthorised : .poweredOn))
                guard !denied else { return }
                let connecting = Task {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    continuation.yield(.connected(Channel()))
                }
                continuation.onTermination = { _ in connecting.cancel() }
            }
        }
    }

    private nonisolated struct Channel: SensorChannel {
        func write(_ data: Data, to characteristic: String) async throws {}
        func notifications(from characteristic: String) -> AsyncStream<Data> { AsyncStream { _ in } }
    }

    /// One reading taken 165 seconds ago, then nothing: the sensor is `Connected` for 15 seconds.
    private nonisolated struct Decoder: SensorDecoder {
        func session(on channel: any SensorChannel, pairing: SensorPairing, since: Date?) -> AsyncThrowingStream<SensorEvent, any Error> {
            AsyncThrowingStream { continuation in
                continuation.yield(.readings([GlucosePoint(time: .now - 165, mmol: 5.6, provenance: .cgm, seq: nil)]))
            }
        }
    }

    /// Secrets kept for the life of the process, so a test leaves nothing in the Keychain.
    nonisolated final class MemoryCredentials: CredentialStore {
        private let secrets = Mutex<[CredentialKey: String]>([:])

        func set(_ secret: String, for key: CredentialKey) throws { secrets.withLock { $0[key] = secret } }
        func get(_ key: CredentialKey) throws -> String? { secrets.withLock { $0[key] } }
        func delete(_ key: CredentialKey) throws { secrets.withLock { $0[key] = nil } }
    }
}
#endif
