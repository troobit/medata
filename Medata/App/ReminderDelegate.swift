import Dosing
import Navigation
import UserNotifications

/// Hands `ReminderActions` what the user does with a reminder (dosing 12.4). The system needs it by
/// the end of the launch, the one it makes in the background for `Log` included.
final class ReminderDelegate: NSObject, UNUserNotificationCenterDelegate {
    private nonisolated let actions: @MainActor () -> ReminderActions

    /// `actions` is called for each response, so it can open a database that could not be opened before.
    init(actions: @escaping @MainActor () -> ReminderActions) {
        self.actions = actions
    }

    /// Makes this the app's delegate, which the system does not keep, and registers the actions.
    func register() {
        let centre = UNUserNotificationCenter.current()
        centre.delegate = self
        centre.setNotificationCategories([ReminderResponse.category])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let chosen = ReminderResponse(action: response.actionIdentifier, request: response.notification.request)
        // Not declared `Sendable`. It is called once, on the main thread, as UIKit requires.
        nonisolated(unsafe) let done = completionHandler
        Task { @MainActor in
            if let chosen { await actions().handle(chosen) }
            done()
        }
    }

    /// A reminder is delivered with the app open too (12.1). Without this the system drops it.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}

extension ReminderActions {
    /// The actions as the app has them. `Adjust` opens the insulin sheet as any other link does, so
    /// it waits for a form that holds typed input (platform 6.10), and the notification itself shows Home.
    init(schedules: ScheduledDoseStore?, reminders: ReminderScheduler?, prefill: EntryPrefill, router: AppRouter) {
        self.init(
            schedules: schedules, reminders: reminders,
            adjust: { occurrence in
                if let occurrence { prefill.insulin = .adjust(occurrence) }
                router.open(.entry(.insulin))
            },
            openHome: { router.select(.home) }
        )
    }
}
