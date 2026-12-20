import Foundation
import Platform

/// The one state the sensor shows in Glucose settings (glucose 6.6).
public enum SensorState: Sendable, Equatable, Codable {
    case notPaired
    /// A sensor is paired and LibreLinkUp is the selected `cgm` connection (5.8).
    case notSelected
    case bluetoothOff
    /// Shown through `PermissionNotice` (platform 3.6).
    case bluetoothDenied
    /// A pairing search is running, or the paired sensor has not been found since launch.
    case searching
    /// A reading was read from the sensor in the last 3 minutes.
    case connected
    case noSignal
    /// The sensor is in range and its values cannot be read, with the reason (6.7).
    case cannotRead(SensorReadFailure)
    case ended

    /// What the state is worked out from.
    public struct Inputs: Sendable, Equatable {
        /// A pairing search is running.
        public var searching: Bool
        /// A sensor's identifier is stored.
        public var paired: Bool
        public var cgmConnection: CgmConnection
        public var bluetoothAccess: PermissionState
        public var bluetoothOff: Bool
        /// The paired sensor has reached the end of its life (6.8).
        public var ended: Bool
        /// What the latest session threw; nil once a reading has been read since.
        public var sessionFailure: SensorReadFailure?
        /// The time of the last reading read from the sensor.
        public var lastReadingAt: Date?
        public var connectedSinceLaunch: Bool

        public init(
            searching: Bool = false, paired: Bool = false, cgmConnection: CgmConnection = .sensor,
            bluetoothAccess: PermissionState = .undetermined, bluetoothOff: Bool = false, ended: Bool = false,
            sessionFailure: SensorReadFailure? = nil, lastReadingAt: Date? = nil, connectedSinceLaunch: Bool = false
        ) {
            self.searching = searching
            self.paired = paired
            self.cgmConnection = cgmConnection
            self.bluetoothAccess = bluetoothAccess
            self.bluetoothOff = bluetoothOff
            self.ended = ended
            self.sessionFailure = sessionFailure
            self.lastReadingAt = lastReadingAt
            self.connectedSinceLaunch = connectedSinceLaunch
        }
    }

    /// A reading this old or newer is `connected`.
    static let signalWindow: TimeInterval = 180

    /// The state at `instant`: the first row of the design's order table that matches. It depends
    /// on the instant, so `connected` becomes `noSignal` with no event.
    public static func derive(_ inputs: Inputs, at instant: Date) -> SensorState {
        if inputs.searching { return .searching }
        if !inputs.paired { return .notPaired }
        if inputs.cgmConnection == .libreLinkUp { return .notSelected }
        if inputs.bluetoothAccess == .denied { return .bluetoothDenied }
        if inputs.bluetoothOff { return .bluetoothOff }
        if inputs.ended { return .ended }
        if let failure = inputs.sessionFailure { return .cannotRead(failure) }
        if let last = inputs.lastReadingAt, instant.timeIntervalSince(last) <= signalWindow { return .connected }
        if !inputs.connectedSinceLaunch { return .searching }
        return .noSignal
    }
}
