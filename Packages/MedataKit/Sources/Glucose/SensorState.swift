import Foundation
import Records

/// The sensor's state in Glucose settings: exactly one of the table of glucose 6.6.
public enum SensorState: Sendable, Equatable, Codable {
    case notPaired
    /// LibreLinkUp is the `cgm` connection (5.8).
    case notSelected
    case bluetoothOff
    /// Shown through `PermissionNotice` (platform 3.6).
    case bluetoothDenied
    case searching
    case connected
    case noSignal
    /// `Cannot read sensor`, with the reason (6.7).
    case cannotRead(SensorReadFailure)
    /// `Sensor ended` (6.8).
    case ended
}

/// What the sensor source knows, from which its state is derived with the `cgm` connection and
/// the instant.
public struct SensorConditions: Sendable, Equatable {
    /// A pairing search is running.
    public var searching: Bool
    /// A peripheral identifier is stored.
    public var paired: Bool
    /// Bluetooth authorisation and power; nil until the central first reports them.
    public var bluetooth: BluetoothState?
    /// The paired sensor has reached the end of its life.
    public var ended: Bool
    /// The failure of the latest session, until a reading is read after it.
    public var failure: SensorReadFailure?
    /// The time of the last reading read from the sensor.
    public var lastReadingAt: Date?
    /// A connection to the sensor has been made since the app launched.
    public var connectedSinceLaunch: Bool

    public init(
        searching: Bool = false, paired: Bool = false, bluetooth: BluetoothState? = nil, ended: Bool = false,
        failure: SensorReadFailure? = nil, lastReadingAt: Date? = nil, connectedSinceLaunch: Bool = false
    ) {
        self.searching = searching
        self.paired = paired
        self.bluetooth = bluetooth
        self.ended = ended
        self.failure = failure
        self.lastReadingAt = lastReadingAt
        self.connectedSinceLaunch = connectedSinceLaunch
    }
}

extension SensorState {
    /// How long the sensor stays `Connected` after the last reading read from it (decision Q18).
    static let signalMilliseconds: Int64 = 3 * 60_000

    /// The state at `instant`: the first row of the design's order table whose condition holds.
    /// Glucose settings evaluates it as time passes, so `Connected` becomes `No signal` with no
    /// event (6.6, 12.3).
    public static func derive(_ conditions: SensorConditions, cgmConnection: CgmConnection, at instant: Date) -> SensorState {
        if conditions.searching { return .searching }
        if !conditions.paired { return .notPaired }
        if cgmConnection == .libreLinkUp { return .notSelected }
        if conditions.bluetooth == .unauthorised { return .bluetoothDenied }
        if conditions.bluetooth == .poweredOff { return .bluetoothOff }
        if conditions.ended { return .ended }
        if let failure = conditions.failure { return .cannotRead(failure) }
        if let last = conditions.lastReadingAt, instant.milliseconds - last.milliseconds <= signalMilliseconds { return .connected }
        if !conditions.connectedSinceLaunch { return .searching }
        return .noSignal
    }
}
