import Foundation
import WidgetShared

/// Turns what the Libre 3+ sends into readings (glucose design, Sensor). Its conformer,
/// `Libre3Decoder`, waits on the capture of the sensor's traffic (glucose design, Not yet
/// designed); until then the app is built with `UnreadableSensorDecoder`.
public protocol SensorDecoder: Sendable {
    /// Runs one session over an open connection: whatever exchange the sensor needs, then live
    /// readings as they are produced and the readings held for `since` onwards.
    func session(on channel: any SensorChannel, pairing: SensorPairing, since: Date?) -> AsyncThrowingStream<SensorEvent, Error>
}

public enum SensorEvent: Sendable {
    case readings([GlucosePoint])
    /// The sensor has reached the end of its life (6.8).
    case ended
}

/// What is kept from pairing a Libre 3+ so that a later session can resume, stored whole under
/// the `sensorPairing` credential. Its content is `Libre3Decoder`'s to define.
public struct SensorPairing: Codable, Sendable, Equatable {
    public var content: Data

    public init(content: Data) {
        self.content = content
    }
}

/// Why a session could not read the sensor's values (6.7). Which failures can be told apart waits
/// on the Libre 3+ capture (glucose design, Not yet designed).
public enum SensorReadFailure: String, Error, Sendable, Equatable, Codable {
    /// What the sensor sent is not in a form the decoder recognises.
    case unrecognised
    /// The sensor refused the session.
    case refused
}

/// The decoder the app is built with until `Libre3Decoder` exists: every session throws
/// `unrecognised`, so a paired sensor shows `Cannot read sensor` and stores nothing (6.7).
public struct UnreadableSensorDecoder: SensorDecoder {
    public init() {}

    public func session(on channel: any SensorChannel, pairing: SensorPairing, since: Date?) -> AsyncThrowingStream<SensorEvent, Error> {
        AsyncThrowingStream { $0.finish(throwing: SensorReadFailure.unrecognised) }
    }
}
