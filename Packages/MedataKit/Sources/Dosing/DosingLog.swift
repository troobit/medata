import Foundation
import Platform

/// The lines logged under the category `dosing` that the phone checks of the dosing design read.
/// Each holds identities, counts, fixed codes and durations only: no units, grams or glucose
/// value (platform 2.5). Each is written once per operation, through the writer's own
/// `Log(category: "dosing")`, which a test can replace with one that records.
enum DosingLog {
    /// What the user chose on a reminder (12.4): `Log`, `Adjust`, or the notification itself.
    enum Action: String {
        case log, adjust, open
    }

    /// One dose read and its calculation (6.6).
    static func doseRead(_ duration: Duration) -> LogLine {
        LogLine("dose_read", .ms(Int(duration / .milliseconds(1))))
    }

    /// One refresh of the reminders: how many requests are pending after it, and how many
    /// delivered notifications it removed (12.3).
    static func remindersRefreshed(pending: Int, deliveredRemoved: Int) -> LogLine {
        LogLine("reminders_refreshed", .labelled("pending", .count(pending)), .labelled("delivered_removed", .count(deliveredRemoved)))
    }

    /// One response to a reminder, and whether it wrote a dose. `failure` is what the write threw (12.5).
    static func reminderAction(_ action: Action, written: Bool, failure: (any Error)? = nil) -> LogLine {
        let fields: [LogField] = [.labelled("action", .code(action.rawValue)), .labelled("written", .count(written ? 1 : 0))]
        guard let failure = failure as NSError? else { return LogLine("reminder_action", fields) }
        return LogLine("reminder_action", fields + [.code("\(failure.domain).\(failure.code)")])
    }

    /// Notification access was asked for (12.8).
    static let permissionRequested = LogLine("notification_permission_requested")

    /// An occurrence of a scheduled dose was logged, by any route (11.5, 11.6, 11.9, 11.10).
    static func occurrenceLogged(_ schedule: UUID) -> LogLine {
        LogLine("occurrence_logged", .labelled("schedule", .id(schedule)))
    }
}
