/// What delivered a reading, stored as the reading's `mark` (glucose 1.1). `manual` is hand
/// entry, which Records writes.
public enum SourceID: String, Sendable, Codable {
    case manual, appleHealth, libreLinkUp, sensor
}

/// Why a source is not working (glucose design, Sources). A closed enum: each case has one line
/// of copy.
public enum SourceFailure: Error, Sendable, Equatable {
    /// A response or sample not in the expected form (3.3).
    case unrecognised
}

/// Which of LibreLinkUp and the sensor reads, chosen only by the user (glucose 5.8).
public enum CgmConnection: String, Sendable, Codable {
    case sensor, libreLinkUp
}
