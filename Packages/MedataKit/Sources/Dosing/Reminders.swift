import Foundation
import Platform
import Records
import Synchronization
import UserNotifications

/// One local notification to schedule for a scheduled dose's occurrence (12.1).
public struct PlannedReminder: Equatable, Sendable {
    /// `dose.<schedule id>.<yyyyMMdd of the due day>.<k>`, `k` counting the repeats from 0.
    public var identifier: String
    /// Year, month, day, hour and minute on the local clock, with no time zone, so the reminder
    /// follows the device's zone with the app not running.
    public var fire: DateComponents
    /// `15 U basal`
    public var title: String
    public var schedule: UUID
    /// The local day the occurrence is due, as `yyyyMMdd`.
    public var dueDay: String
}

/// Which reminders should be pending (12.1, 12.2, 12.6). Pure: the schedules, the clock and the
/// zone are passed in.
public enum ReminderPlan {
    /// The system keeps at most this many pending notifications for an app.
    public static let limit = 64

    /// For each schedule that is on: its outstanding occurrence, and the next `days` occurrences
    /// not logged, `days = min(7, ⌊64 ÷ (schedules on × (repeats + 1))⌋)`. Each has a reminder at
    /// `due + k × interval` minutes for `k` in `0…repeats`, kept where it is after `now` and
    /// before the schedule's next due instant. The plan is sorted by fire time and cut to the
    /// first 64; a schedule has at most `repeats + 1` reminders in any 24 hours, so the cut
    /// leaves every reminder of the coming `days` days.
    public static func make(schedules: [ScheduledDose], interval: Int, repeats: Int, now: Date, zone: TimeZone) -> [PlannedReminder] {
        let active = schedules.filter(\.isOn)
        guard !active.isEmpty, repeats >= 0 else { return [] }
        let days = min(7, limit / (active.count * (repeats + 1)))
        let calendar = calendar(in: zone)

        var planned: [(at: Date, reminder: PlannedReminder)] = []
        for schedule in active {
            guard let effectiveFrom = schedule.effectiveFrom else { continue }
            var dues = ScheduleClock.outstanding(schedule, now: now, zone: zone).map { [$0.due] } ?? []
            var due = now
            for _ in 0..<days {
                repeat {
                    due = ScheduleClock.nextDue(after: due, minuteOfDay: schedule.minuteOfDay, zone: zone)
                } while schedule.hasLogged(due)
                if due > effectiveFrom { dues.append(due) }
            }
            for due in dues {
                let next = ScheduleClock.nextDue(after: due, minuteOfDay: schedule.minuteOfDay, zone: zone)
                let day = dueDay(of: due, zone: zone)
                for number in 0...repeats {
                    let fire = due + Double(number * interval) * 60
                    guard fire > now, fire < next else { continue }
                    planned.append((fire, PlannedReminder(
                        identifier: "\(prefix(schedule.id, day))\(number)",
                        fire: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire),
                        title: "\(schedule.units) U \(schedule.kind.rawValue)",
                        schedule: schedule.id, dueDay: day
                    )))
                }
            }
        }
        return planned
            .sorted { ($0.at, $0.reminder.identifier) < ($1.at, $1.reminder.identifier) }
            .prefix(limit)
            .map(\.reminder)
    }

    /// What the identifier of every reminder of one occurrence starts with.
    static func prefix(_ schedule: UUID, _ dueDay: String) -> String {
        "dose.\(schedule.uuidString).\(dueDay)."
    }

    /// The local day of a due instant, as `yyyyMMdd`.
    static func dueDay(of due: Date, zone: TimeZone) -> String {
        let day = calendar(in: zone).dateComponents([.year, .month, .day], from: due)
        return String(format: "%04d%02d%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    /// The occurrence of a schedule due on a local day given as `yyyyMMdd`, with the schedule's
    /// time as it stands; nil where the day cannot be read.
    static func occurrence(of schedule: ScheduledDose, dueDay: String, zone: TimeZone) -> Occurrence? {
        guard dueDay.count == 8, let number = Int(dueDay) else { return nil }
        let components = DateComponents(
            year: number / 10_000, month: number / 100 % 100, day: number % 100,
            hour: schedule.minuteOfDay / 60, minute: schedule.minuteOfDay % 60
        )
        return calendar(in: zone).date(from: components).map { Occurrence(schedule: schedule.id, due: $0) }
    }

    private static func calendar(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
}

// MARK: - Scheduling

/// The calls of `UNUserNotificationCenter` the reminders use, so a test can stand in for it.
public protocol NotificationCentre: Sendable {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    func pendingNotificationRequests() async -> [UNNotificationRequest]
    func add(_ request: UNNotificationRequest) async throws
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    /// The request identifiers of the notifications in Notification Centre.
    func deliveredIdentifiers() async -> [String]
    func removeDeliveredNotifications(withIdentifiers identifiers: [String])
}

extension UNUserNotificationCenter: NotificationCentre {
    public func authorizationStatus() async -> UNAuthorizationStatus {
        await notificationSettings().authorizationStatus
    }

    public func deliveredIdentifiers() async -> [String] {
        await deliveredNotifications().map(\.request.identifier)
    }
}

/// Makes the pending and delivered notifications match the plan (12.1 to 12.3, 12.6). Dosing is
/// the only user of local notifications, so every pending request is its own. The app creates one
/// scheduler; copies run their refreshes one at a time.
public struct ReminderScheduler: Sendable {
    /// The category of every reminder; `category` is what the app registers for it.
    public static let categoryIdentifier = "scheduledDose"
    /// `userInfo` keys: the schedule's identity and the local due day as `yyyyMMdd`.
    public static let scheduleKey = "schedule", dueDayKey = "dueDay"

    /// `Log` writes the dose without opening the app; `Adjust` opens it (12.4).
    public static var category: UNNotificationCategory {
        UNNotificationCategory(
            identifier: categoryIdentifier,
            actions: [
                UNNotificationAction(identifier: ReminderActions.log, title: "Log", options: []),
                UNNotificationAction(identifier: ReminderActions.adjust, title: "Adjust", options: [.foreground]),
            ],
            intentIdentifiers: []
        )
    }

    let schedules: ScheduledDoseStore
    private let centre: any NotificationCentre
    let log: Log
    private let queue = SerialQueue()

    /// Reads the schedules, the reminder settings, the clock and the zone through `schedules`.
    public init(centre: any NotificationCentre, schedules: ScheduledDoseStore, log: Log = Log(category: "dosing")) {
        self.centre = centre
        self.schedules = schedules
        self.log = log
    }

    /// Plans, then removes the pending requests that are not in the plan, adds the ones missing
    /// from it and removes the delivered notifications whose occurrence is not outstanding. A
    /// refresh waits for the one before it, so the last one asked for decides.
    public func refresh() async {
        await queue.run { await apply() }
    }

    /// Notification access as the platform's notice shows it (12.9).
    public func permission() async -> PermissionState {
        switch await centre.authorizationStatus() {
        case .notDetermined: .undetermined
        case .denied: .denied
        default: .granted
        }
    }

    /// Asks for notification access while it has not been asked for, and not otherwise (12.8).
    /// The reminders are refreshed once access is given, since requests added before it fail.
    public func requestPermissionIfUndetermined() async -> PermissionState {
        let state = await permission()
        guard state == .undetermined else { return state }
        log.info(DosingLog.permissionRequested)
        guard (try? await centre.requestAuthorization(options: [.alert, .sound])) == true else { return await permission() }
        await refresh()
        return .granted
    }

    private func apply() async {
        let now = schedules.now(), zone = schedules.zone()
        let stored = schedules.all(), settings = schedules.settings.read()
        let outstanding: [Occurrence]
        do {
            outstanding = try await schedules.storage.database.read { [schedules] in try schedules.outstanding(at: now, in: $0) }
        } catch {
            log.error("reminder_refresh_failed")
            return
        }
        let current = Set(outstanding.map { ReminderPlan.prefix($0.schedule, ReminderPlan.dueDay(of: $0.due, zone: zone)) })
        // An occurrence a link row marks logged, where the app stopped before the schedule was
        // told, is outstanding to the plan and to nothing else.
        let logged = Set(
            stored.compactMap { ScheduleClock.outstanding($0, now: now, zone: zone) }
                .map { ReminderPlan.prefix($0.schedule, ReminderPlan.dueDay(of: $0.due, zone: zone)) }
        ).subtracting(current)
        let plan = ReminderPlan.make(
            schedules: stored, interval: settings.reminderInterval.raw, repeats: settings.repeats.raw, now: now, zone: zone
        ).filter { !logged.contains(ReminderPlan.prefix($0.schedule, $0.dueDay)) }

        let pending = await centre.pendingNotificationRequests()
        let planned = Set(plan.map(\.identifier))
        let unplanned = pending.map(\.identifier).filter { !planned.contains($0) }
        if !unplanned.isEmpty {
            centre.removePendingNotificationRequests(withIdentifiers: unplanned)
        }
        // A request added under an identifier that is pending replaces it.
        var failed = 0
        for reminder in plan where !pending.contains(where: { Self.matches($0, reminder) }) {
            do {
                try await centre.add(Self.request(reminder))
            } catch {
                failed += 1
            }
        }
        if failed > 0 {
            log.error("reminder_add_failed", .count(failed))
        }

        let ended = await centre.deliveredIdentifiers().filter { identifier in !current.contains { identifier.hasPrefix($0) } }
        if !ended.isEmpty {
            centre.removeDeliveredNotifications(withIdentifiers: ended)
        }
        log.info(DosingLog.remindersRefreshed(pending: plan.count - failed, deliveredRemoved: ended.count))
    }

    /// A title, the default sound, the category and the occurrence, and nothing else: no body,
    /// subtitle, badge or interruption level (12.1, 12.7). The trigger is the local date and
    /// time, once, so it fires with the app not running.
    static func request(_ reminder: PlannedReminder) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.sound = .default
        content.categoryIdentifier = categoryIdentifier
        content.userInfo = [scheduleKey: reminder.schedule.uuidString, dueDayKey: reminder.dueDay]
        return UNNotificationRequest(
            identifier: reminder.identifier, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: reminder.fire, repeats: false)
        )
    }

    /// Whether a pending request is this reminder as it is now planned: a change of the
    /// schedule's units, kind or time keeps the identifier and changes the title or the time.
    private static func matches(_ request: UNNotificationRequest, _ reminder: PlannedReminder) -> Bool {
        guard request.identifier == reminder.identifier, request.content.title == reminder.title,
              let trigger = request.trigger as? UNCalendarNotificationTrigger else { return false }
        let (held, fire) = (trigger.dateComponents, reminder.fire)
        return (held.year, held.month, held.day, held.hour, held.minute) == (fire.year, fire.month, fire.day, fire.hour, fire.minute)
    }
}

/// Runs one body at a time, in the order asked.
private final class SerialQueue: Sendable {
    private let last = Mutex<Task<Void, Never>?>(nil)

    func run(_ body: @escaping @Sendable () async -> Void) async {
        let task = last.withLock { last in
            let previous = last
            let task = Task {
                await previous?.value
                await body()
            }
            last = task
            return task
        }
        await task.value
    }
}

// MARK: - Notification actions

/// What the user chose on a reminder: the action, and the occurrence the notification names.
public struct ReminderResponse: Equatable, Sendable {
    public var action: String
    public var schedule: UUID
    /// The local due day as `yyyyMMdd`.
    public var dueDay: String

    public init(action: String, schedule: UUID, dueDay: String) {
        self.action = action
        self.schedule = schedule
        self.dueDay = dueDay
    }

    /// From a notification response's action identifier and its request's `userInfo`; nil where
    /// the notification is not a reminder.
    public init?(action: String, userInfo: [AnyHashable: Any]) {
        guard let schedule = (userInfo[ReminderScheduler.scheduleKey] as? String).flatMap(UUID.init(uuidString:)),
              let dueDay = userInfo[ReminderScheduler.dueDayKey] as? String else { return nil }
        self.init(action: action, schedule: schedule, dueDay: dueDay)
    }
}

/// Acts on a reminder's `Log`, `Adjust` and tap (12.4). The app's notification delegate calls
/// `handle`; it runs in a background launch for `Log`.
public struct ReminderActions: Sendable {
    public static let log = "log", adjust = "adjust"

    private let scheduler: ReminderScheduler
    private let adjust: @MainActor @Sendable (Occurrence) -> Void
    private let openHome: @MainActor @Sendable () -> Void

    /// `adjust` opens the insulin sheet for the occurrence; `openHome` selects Home. Both are the
    /// app's, since the router and the entry sheet's prefill are.
    public init(
        scheduler: ReminderScheduler, adjust: @escaping @MainActor @Sendable (Occurrence) -> Void,
        openHome: @escaping @MainActor @Sendable () -> Void
    ) {
        self.scheduler = scheduler
        self.adjust = adjust
        self.openHome = openHome
    }

    /// `Log` writes the dose at the present instant where the occurrence is outstanding, then
    /// refreshes; where the write throws nothing is refreshed, so the remaining reminders are
    /// still delivered (12.5). The occurrence is the schedule's on the notification's due day in
    /// the current zone, with the schedule's time as it stands.
    public func handle(_ response: ReminderResponse) async {
        let schedules = scheduler.schedules
        let occurrence = schedules.all().first { $0.id == response.schedule }
            .flatMap { ReminderPlan.occurrence(of: $0, dueDay: response.dueDay, zone: schedules.zone()) }
        let log = scheduler.log
        switch response.action {
        case Self.log:
            do {
                // With the schedule gone nothing is written, and the refresh removes its notifications.
                let written = try occurrence.map { try schedules.log($0, at: schedules.now()) } ?? false
                log.info(DosingLog.reminderAction(.log, written: written))
            } catch {
                return log.error(DosingLog.reminderAction(.log, written: false, failure: error))
            }
            await scheduler.refresh()
        case Self.adjust:
            log.info(DosingLog.reminderAction(.adjust, written: false))
            guard let occurrence else { return }
            await adjust(occurrence)
        case UNNotificationDefaultActionIdentifier:
            log.info(DosingLog.reminderAction(.open, written: false))
            await openHome()
        default:
            break
        }
    }
}
