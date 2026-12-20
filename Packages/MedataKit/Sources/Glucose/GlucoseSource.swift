import Foundation

/// What delivered a reading, stored as the reading's `mark` (glucose 1.1). `manual` is hand
/// entry, which Records writes.
public enum SourceID: String, Sendable, Codable {
    case manual, appleHealth, libreLinkUp, sensor
}

/// A source of readings (glucose design, Sources). Each is built with the `GlucoseIngestor` and
/// calls `ingest` itself; connecting is on the concrete type. A new source is a new conformer and
/// a `SourceID` case.
public protocol GlucoseSource: Sendable {
    var id: SourceID { get }
    /// Begins reading; safe to call again.
    func start() async
    /// Stops reading and keeps credentials or pairing (5.8).
    func stop() async
    /// Stops reading, then removes credentials or pairing; every reading stays (3.4).
    func disconnect() async
    /// Each status the source takes, for Glucose settings (12.3).
    var statuses: AsyncStream<SourceStatus> { get }
}

/// What Glucose settings shows for a source (3.2). There is no case for connected without a
/// verdict: a connected source is `working`, `noReadingsReceived` or `notWorking` with a reason.
public enum SourceState: Sendable, Equatable, Codable {
    case notConnected
    /// The one of LibreLinkUp and the sensor that is not the `cgm` connection (5.8).
    case notSelected
    case working
    /// Apple Health, connected, before any sample has been received (4.4).
    case noReadingsReceived
    case notWorking(SourceFailure)
    /// The sensor's state, from the table of 6.6.
    case sensor(SensorState)
}

public struct SourceStatus: Sendable, Equatable, Codable {
    public let state: SourceState
    /// The time of the last reading the source delivered (12.1).
    public let lastReadingAt: Date?
    /// LibreLinkUp: the time of the last successful fetch (5.6, 12.2).
    public let lastSuccessAt: Date?

    public init(state: SourceState, lastReadingAt: Date? = nil, lastSuccessAt: Date? = nil) {
        self.state = state
        self.lastReadingAt = lastReadingAt
        self.lastSuccessAt = lastSuccessAt
    }
}

/// Why a source is not working (glucose design, Sources). A closed enum: each case has one line
/// of copy, in the app.
public enum SourceFailure: String, Error, Sendable, Equatable, Codable {
    /// Any source: a response or sample not in the expected form (3.3).
    case unrecognised
    /// LibreLinkUp rejects the stored email and password (5.7).
    case signInRejected
    /// LibreLinkUp asks for terms, privacy or email confirmation in its own app (5.1).
    case accountStepPending
    /// Connecting a LibreLinkUp account that follows no one (5.2).
    case followsNoOne
    /// Connecting a LibreLinkUp account that follows more than one person (5.2).
    case followsSeveral
    /// LibreLinkUp signals the request rate (5.5, 5.6).
    case tooFrequent
    /// LibreLinkUp refuses the client version (5.6).
    case updateRequired
    /// A network failure or timeout (5.6).
    case unreachable
    /// `Credentials.get` throws (5.6).
    case credentialsUnavailable
    /// A HealthKit query fails for a reason other than the phone being locked (3.2).
    case healthUnavailable
}

/// Which of LibreLinkUp and the sensor reads, chosen only by the user (glucose 5.8).
public enum CgmConnection: String, Sendable, Codable {
    case sensor, libreLinkUp
}

/// A source's connected flag and last status in `UserDefaults`, under `glucose.source.<id>.*`, so
/// a relaunch shows the last reading time at once (glucose design, Sources).
public struct SourceDefaults: Sendable {
    public let id: SourceID
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults

    public init(_ id: SourceID, defaults: UserDefaults) {
        self.id = id
        self.defaults = defaults
    }

    /// Whether the user has connected the source; false until they do (3.1).
    public var connected: Bool {
        get { defaults.bool(forKey: key("connected")) }
        nonmutating set { defaults.set(newValue, forKey: key("connected")) }
    }

    /// The last status the source took; nil before any, or when the stored one cannot be read.
    public var status: SourceStatus? {
        get { defaults.data(forKey: key("status")).flatMap { try? JSONDecoder().decode(SourceStatus.self, from: $0) } }
        nonmutating set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key("status")) }
    }

    private func key(_ name: String) -> String {
        "glucose.source.\(id.rawValue).\(name)"
    }
}
