import Foundation

/// One time a scheduled dose comes due (dosing 11.4).
public struct Occurrence: Hashable, Codable, Sendable {
    public var schedule: UUID
    public var due: Date

    public init(schedule: UUID, due: Date) {
        self.schedule = schedule
        self.due = due
    }
}
