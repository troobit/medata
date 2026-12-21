import Foundation

/// Where a reading came from. The raw value is the reading's `mark` (glucose 1.1).
public enum SourceID: String, Sendable, Codable {
    case manual, appleHealth, libreLinkUp, sensor
}

/// Which of the sensor and LibreLinkUp reads; changed only by the user (glucose 5.8).
public enum CgmConnection: String, Sendable, Codable, CaseIterable {
    case sensor, libreLinkUp
}

/// One of the three places readings come from (glucose design, Sources). A source only produces
/// deliveries and hands them to the ingestor; connecting is on the concrete type.
public protocol GlucoseSource: Sendable {
    var id: SourceID { get }
    /// Begins reading. Safe to call again.
    func start() async
    /// Stops reading and keeps the credentials or pairing (5.8).
    func stop() async
    /// Stops, then removes the credentials or pairing. Readings stay (3.4).
    func disconnect() async
    /// The source's status now.
    var status: SourceStatus { get async }
    /// The source's status, each time it changes.
    var statuses: AsyncStream<SourceStatus> { get }
}

/// The one state a source shows (3.2). There is no case for connected without a verdict: a
/// connected source is working, has received nothing yet, or is not working with a reason.
public enum SourceState: Sendable, Equatable, Codable {
    case notConnected
    /// Set up, and the other `cgm` connection is the selected one (5.8).
    case notSelected
    case working
    /// Apple Health, connected, before any sample has ever been delivered (4.4).
    case noReadingsReceived
    case notWorking(SourceFailure)
    /// The sensor shows the states of its own table (6.6).
    case sensor(SensorState)
}

public struct SourceStatus: Sendable, Equatable, Codable {
    public let state: SourceState
    /// The time of the last reading the source delivered (12.1).
    public let lastReadingAt: Date?
    /// LibreLinkUp: the last successful fetch (5.6, 12.2).
    public let lastSuccessAt: Date?

    public init(state: SourceState, lastReadingAt: Date? = nil, lastSuccessAt: Date? = nil) {
        self.state = state
        self.lastReadingAt = lastReadingAt
        self.lastSuccessAt = lastSuccessAt
    }
}

/// Why a source is not working (glucose design, Sources). Closed: each case has one line of copy
/// in the app.
public enum SourceFailure: String, Sendable, Equatable, Codable, CaseIterable {
    /// Any source: a response or sample not in the expected form (3.3).
    case unrecognised
    /// LibreLinkUp rejects the stored email and password (5.7).
    case signInRejected
    /// LibreLinkUp asks for terms, privacy or email confirmation in its own app (5.1).
    case accountStepPending
    /// The LibreLinkUp account follows no one, or more than one person (5.2).
    case followsNoOne, followsSeveral
    /// LibreLinkUp signals the request rate (5.5, 5.6).
    case tooFrequent
    /// LibreLinkUp refuses the client version (5.6).
    case updateRequired
    /// Network failure or timeout (5.6).
    case unreachable
    /// The stored credentials cannot be read (5.6).
    case credentialsUnavailable
    /// A HealthKit query fails for a reason other than the phone being locked (3.2).
    case healthUnavailable
}

/// A source's connected flag and last status, kept under `glucose.source.<id>.*` so that a
/// relaunch shows the last reading time at once (glucose design, Sources).
public struct SourceStatusStore: Sendable {
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let prefix: String

    public init(_ id: SourceID, defaults: UserDefaults) {
        self.defaults = defaults
        prefix = "glucose.source.\(id.rawValue)."
    }

    /// Whether the user has connected the source and not disconnected it since.
    public var connected: Bool {
        get { defaults.bool(forKey: prefix + "connected") }
        nonmutating set { defaults.set(newValue, forKey: prefix + "connected") }
    }

    /// The last status saved; nil when none was, or it cannot be read. Setting nil removes it.
    public var status: SourceStatus? {
        get { defaults.data(forKey: prefix + "status").flatMap { try? JSONDecoder().decode(SourceStatus.self, from: $0) } }
        nonmutating set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: prefix + "status") }
    }
}
