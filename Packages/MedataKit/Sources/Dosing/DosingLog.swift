import Foundation
import Platform

/// Every line logged under the category `dosing`. Each holds identities, counts, fixed codes and
/// durations only: no units, grams or glucose value (platform 2.5), which `DosingLogTests` checks.
public enum DosingLog {
    /// What could not be done. Its line carries what was thrown, as `domain.code`.
    public enum Failure: Sendable, CaseIterable {
        case doseRead, homeRead, noeat, reminderRead, scheduleConfirm

        fileprivate var event: StaticString {
            switch self {
            case .doseRead: "dose_read_failed"
            case .homeRead: "home_read_failed"
            case .noeat: "noeat_failed"
            case .reminderRead: "reminder_read_failed"
            case .scheduleConfirm: "schedule_confirm_failed"
            }
        }
    }

    /// One dose read and its calculation, which have 300 ms (6.6).
    static func doseRead(since start: ContinuousClock.Instant) -> LogLine {
        LogLine("dose_read", .ms(since: start))
    }

    public static func failed(_ failure: Failure, _ error: any Error) -> LogLine {
        LogLine(failure.event, code(error))
    }

    /// One refresh of the reminders: how many requests are pending after it, and how many
    /// delivered notifications it removed (12.3).
    static func remindersRefreshed(pending: Int, deliveredRemoved: Int) -> LogLine {
        LogLine("reminders_refreshed", .named("pending", .count(pending)), .named("delivered_removed", .count(deliveredRemoved)))
    }

    /// How many reminders the system refused in one refresh.
    static func remindersNotAdded(_ count: Int) -> LogLine {
        LogLine("reminder_add_failed", .count(count))
    }

    /// One response to a reminder, and whether it wrote a dose, as 1 or 0. `failure` is what the
    /// write threw (12.5).
    static func reminderAction(_ action: ReminderResponse.Action, written: Bool, failure: (any Error)? = nil) -> LogLine {
        let (action, written) = (LogField.named("action", .code(action.rawValue)), LogField.named("written", .count(written ? 1 : 0)))
        guard let failure else { return LogLine("reminder_action", action, written) }
        return LogLine("reminder_action", action, written, code(failure))
    }

    /// Notification access was asked for (12.8).
    static let permissionRequested = LogLine("notification_permission_requested")

    /// An occurrence of a scheduled dose was logged, by any route (11.5, 11.6, 11.9, 11.10).
    static func occurrenceLogged(_ schedule: UUID) -> LogLine {
        LogLine("occurrence_logged", .named("schedule", .id(schedule)))
    }

    private static func code(_ error: any Error) -> LogField {
        let error = error as NSError
        return .code("\(error.domain).\(error.code)")
    }
}
