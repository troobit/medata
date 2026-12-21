import Dosing
import Navigation
import UserNotifications

/// Receives what the user chose on a scheduled dose's reminder (dosing 12.4). `MedataApp.init`
/// sets it as the notification centre's delegate, so it exists when the system launches the app
/// in the background for `Log`.
final class ReminderDelegate: NSObject, UNUserNotificationCenterDelegate {
    private let actions: ReminderActions

    init(actions: ReminderActions) {
        self.actions = actions
    }

    /// `Adjust` opens the insulin sheet for the occurrence; the router defers it while a surface
    /// holds work (platform 6.10). A tap on the notification selects Home.
    static func actions(scheduler: ReminderScheduler, router: AppRouter, prefill: EntryPrefill) -> ReminderActions {
        ReminderActions(
            scheduler: scheduler,
            adjust: { occurrence in
                prefill.insulin = .adjust(occurrence)
                router.open(.entry(.insulin))
            },
            openHome: { router.select(.home) }
        )
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let userInfo = response.notification.request.content.userInfo
        guard let response = ReminderResponse(action: response.actionIdentifier, userInfo: userInfo) else { return }
        await actions.handle(response)
    }

    /// A reminder that comes due with the app open is shown as it is otherwise (dosing 12.1).
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
