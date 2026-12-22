#if DEBUG
import Dosing
import Foundation
import Synchronization
import UserNotifications

/// A notification centre a Debug build uses when `MEDATA_NOTIFICATIONS` names the access it
/// starts with: `undetermined`, `denied` or `granted`. A request made while undetermined is
/// answered with a refusal, so a UI test sees that the request was made, and when, by the denied
/// notice. It schedules and delivers nothing.
final class DebugNotifications: NotificationCentre {
    private let status: Mutex<UNAuthorizationStatus>

    init?() {
        switch ProcessInfo.processInfo.environment["MEDATA_NOTIFICATIONS"] {
        case "undetermined": status = Mutex(.notDetermined)
        case "denied": status = Mutex(.denied)
        case "granted": status = Mutex(.authorized)
        default: return nil
        }
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        status.withLock { $0 }
    }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        status.withLock { $0 = .denied }
        return false
    }

    func pendingNotificationRequests() async -> [UNNotificationRequest] { [] }
    func add(_ request: UNNotificationRequest) async throws {}
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {}
    func deliveredIdentifiers() async -> [String] { [] }
    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {}
}
#endif
