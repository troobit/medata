import Foundation
import WidgetShared

/// The open connection to the Libre 3+, as the decoder uses it. Made by `SensorLink`, so the
/// decoder imports no CoreBluetooth. A characteristic is named by its UUID string.
public protocol SensorChannel: Sendable {
    func write(_ data: Data, to characteristic: String) async throws
    func notifications(from characteristic: String) -> AsyncStream<Data>
}

/// What is kept from pairing a Libre 3+ so that a later session can resume, stored whole under
/// the `sensorPairing` credential. Its content is the decoder's to define.
public struct SensorPairing: Codable, Sendable, Equatable {
    public var content: Data

    public init(content: Data = Data()) {
        self.content = content
    }
}

public enum SensorEvent: Sendable {
    /// Readings as the sensor produced them, live or held.
    case readings([GlucosePoint])
    /// The sensor has reached the end of its life (6.8).
    case ended
}

/// Why a paired sensor's values cannot be read (6.7).
public enum SensorReadFailure: String, Error, Sendable, Equatable, Codable {
    /// What the sensor sent is not in the expected form.
    case unrecognised
    /// The sensor refused the session.
    case refused
}

/// Turns what the sensor sends into readings (glucose design, Sensor).
public protocol SensorDecoder: Sendable {
    /// Runs one session over an open connection: whatever exchange the sensor needs, then live
    /// readings as they are produced and the readings held for `since` onwards.
    func session(on channel: any SensorChannel, pairing: SensorPairing, since: Date?) -> AsyncThrowingStream<SensorEvent, Error>
}

/// The decoder the app is built with until the Libre 3+ decoder is designed: every session throws
/// `unrecognised`, so a paired sensor shows `Cannot read sensor` and stores nothing (6.7).
public struct PendingSensorDecoder: SensorDecoder {
    public init() {}

    public func session(on channel: any SensorChannel, pairing: SensorPairing, since: Date?) -> AsyncThrowingStream<SensorEvent, Error> {
        AsyncThrowingStream { $0.finish(throwing: SensorReadFailure.unrecognised) }
    }
}
