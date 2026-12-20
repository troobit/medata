/// Where a reading came from. The raw value is the reading's `mark` (glucose 1.1).
public enum SourceID: String, Sendable, Codable {
    case manual, appleHealth, libreLinkUp, sensor
}

/// Which of the sensor and LibreLinkUp reads; changed only by the user (glucose 5.8).
public enum CgmConnection: String, Sendable, Codable, CaseIterable {
    case sensor, libreLinkUp
}
