import Foundation

/// How often the live camera works (estimation design, Capture surface; 14.1). Times are seconds,
/// as ARKit stamps its frames.
public enum LiveRate {
    /// The live segmenter starts at most four times a second.
    public static let segmentation: TimeInterval = 0.25
    /// Tilt and distance are published at most ten times a second.
    public static let telemetry: TimeInterval = 0.1
}

/// Lets something happen at most once per `interval`.
public struct Throttle: Sendable {
    public let interval: TimeInterval
    private var last: TimeInterval?

    public init(interval: TimeInterval) {
        self.interval = interval
    }

    /// Whether it may happen at `time`; if so, `time` is when it last did.
    public mutating func allows(at time: TimeInterval) -> Bool {
        if let last, time - last < interval { return false }
        last = time
        return true
    }
}

/// The live segmenter's schedule: a run starts only when the last has finished, and at most four
/// times a second, so one run at most is in flight.
public struct LiveRuns: Sendable {
    private var throttle = Throttle(interval: LiveRate.segmentation)
    public private(set) var running = false

    public init() {}

    /// Whether a run starts at `time`; if so, it is running until `finish`.
    public mutating func start(at time: TimeInterval) -> Bool {
        guard !running, throttle.allows(at: time) else { return false }
        running = true
        return true
    }

    public mutating func finish() {
        running = false
    }
}
