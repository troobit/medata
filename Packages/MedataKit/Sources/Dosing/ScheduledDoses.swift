import Foundation

/// One time a scheduled dose is due: the schedule and the due instant (dosing design, Scheduled
/// doses). There is no stored occurrence.
public struct Occurrence: Hashable, Codable, Sendable {
    public var schedule: UUID
    public var due: Date

    public init(schedule: UUID, due: Date) {
        self.schedule = schedule
        self.due = due
    }
}
