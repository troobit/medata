import Foundation
import Platform
import Records
import UserNotifications

/// One local notification for a scheduled dose that is due (dosing 12.1, 12.2).
public struct PlannedReminder: Equatable, Sendable {
    /// `dose.<schedule id>.<due day>.<repeat>`, the same each time the plan is made.
    public let identifier: String
    /// The year, month, day, hour and minute it fires at, on whatever clock the phone then has: there
    /// is no time zone in it.
    public let fire: DateComponents
    /// `15 U basal`
    public let title: String
    public let schedule: UUID
    /// The local day its occurrence was due, as `20270115`. A repeat can fire on the day after.
    public let dueDay: String
}

/// Which reminders are to be delivered, worked out from the schedules and the clock alone.
public enum ReminderPlan {
    /// How many local notifications the system keeps for an app. All of the app's are these.
    static let limit = 64

    /// The reminders of each dose that is on: those left of its outstanding occurrence, and those of
    /// the next occurrences not yet logged, for as many days, up to 7, as the limit has room for
    /// (12.6). One comes at the due time and one after each `interval` minutes, `repeats` times, until
    /// the dose next comes due (12.2, 11.4).
    ///
    /// In the order they fire. The first 64 hold every reminder of those days, since a dose has at
    /// most `repeats + 1` in any 24 hours.
    public static func make(schedules: [ScheduledDose], interval: Int, repeats: Int, now: Date, zone: TimeZone) -> [PlannedReminder] {
        let on = schedules.filter(\.isOn)
        guard !on.isEmpty else { return [] }
        let days = min(7, limit / (on.count * (repeats + 1)))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone

        var reminders: [(fire: Date, reminder: PlannedReminder)] = []
        for dose in on {
            func next(after instant: Date) -> Date { ScheduleClock.nextDue(after: instant, minuteOfDay: dose.minuteOfDay, zone: zone) }
            var occurrences = [ScheduleClock.outstanding(dose, now: now, zone: zone)?.due].compactMap(\.self)
            // One logged before its time is passed over (12.1).
            var due = next(after: max(now, dose.loggedThrough ?? now))
            for _ in 0..<days {
                occurrences.append(due)
                due = next(after: due)
            }
            for due in occurrences {
                let (dueDay, end) = (ScheduleClock.day(of: due, zone: zone), next(after: due))
                for k in 0...repeats {
                    let fire = due + Double(k * interval * 60)
                    guard fire > now, fire < end else { continue }
                    reminders.append((fire, PlannedReminder(
                        identifier: "dose.\(dose.id.uuidString).\(dueDay).\(k)",
                        fire: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire),
                        title: "\(dose.units) U \(dose.kind.rawValue)", schedule: dose.id, dueDay: dueDay
                    )))
                }
            }
        }
        return reminders.sorted { $0.fire < $1.fire }.prefix(limit).map(\.reminder)
    }
}

// MARK: Notifications

/// The calls of `UNUserNotificationCenter` that reminders use, so the tests can stand in for it.
public protocol NotificationCentre: Sendable {
    func pendingNotificationRequests() async -> [UNNotificationRequest]
    /// The requests of the notifications delivered and still listed.
    func deliveredRequests() async -> [UNNotificationRequest]
    /// Replaces a pending request with the same identifier.
    func add(_ request: UNNotificationRequest) async throws
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func removeDeliveredNotifications(withIdentifiers identifiers: [String])
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
}

extension UNUserNotificationCenter: NotificationCentre {
    public func deliveredRequests() async -> [UNNotificationRequest] {
        await deliveredNotifications().map(\.request)
    }

    public func authorizationStatus() async -> UNAuthorizationStatus {
        await notificationSettings().authorizationStatus
    }
}

extension PlannedReminder {
    /// The category whose actions a reminder offers.
    static let category = "scheduledDose"

    private enum Key {
        static let schedule = "schedule", dueDay = "dueDay"
    }

    /// An ordinary local notification with a title and the default sound (12.1, 12.7), which fires
    /// once with the app not running.
    var request: UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.sound = .default
        content.categoryIdentifier = Self.category
        content.userInfo = [Key.schedule: schedule.uuidString, Key.dueDay: dueDay]
        return UNNotificationRequest(identifier: identifier, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: fire, repeats: false))
    }

    /// The reminder a request was made from. Nil for a request that is no reminder.
    init?(_ request: UNNotificationRequest) {
        guard let (schedule, dueDay) = Self.occurrence(of: request),
              let fire = (request.trigger as? UNCalendarNotificationTrigger)?.dateComponents
        else { return nil }
        identifier = request.identifier
        // The parts it was given, without any the system adds.
        self.fire = DateComponents(year: fire.year, month: fire.month, day: fire.day, hour: fire.hour, minute: fire.minute)
        title = request.content.title
        self.schedule = schedule
        self.dueDay = dueDay
    }

    /// The scheduled dose and the due day a notification is for.
    static func occurrence(of request: UNNotificationRequest) -> (schedule: UUID, dueDay: String)? {
        let info = request.content.userInfo
        guard let schedule = (info[Key.schedule] as? String).flatMap(UUID.init(uuidString:)), let dueDay = info[Key.dueDay] as? String else { return nil }
        return (schedule, dueDay)
    }
}

/// Keeps the notifications the system holds as `ReminderPlan` has them.
///
/// Refreshes run one after another. Each reads the schedules as it starts, so the last to run has
/// seen every change made before it was asked for.
public actor ReminderScheduler {
    private let schedules: ScheduledDoseStore
    private let centre: any NotificationCentre
    private let log: Log
    private var last: Task<Void, Never>?

    /// `schedules` is only read, with its insulin settings, clock and zone.
    public init(schedules: ScheduledDoseStore, centre: any NotificationCentre, log: Log = Log(category: "dosing")) {
        self.schedules = schedules
        self.centre = centre
        self.log = log
    }

    /// Refreshes now and after each change of an insulin setting, until cancelled. The app runs it
    /// from launch (12.6).
    public func run() async {
        let changes = schedules.settings.changes()
        await refresh()
        for await _ in changes { await refresh() }
    }

    /// Adds the reminders the system does not hold, removes those no longer planned, and removes
    /// those delivered for an occurrence that has ended (12.3). Returns when that is done.
    public func refresh() async {
        let previous = last
        let next = Task {
            await previous?.value
            await match()
        }
        last = next
        await next.value
    }

    /// Asks to notify where the user has not been asked (12.8), and returns what then holds.
    public func requestPermissionIfUndetermined() async -> PermissionState {
        let state = await permission()
        guard state == .undetermined else { return state }
        log.info("notification_permission_requested")
        _ = try? await centre.requestAuthorization(options: [.alert, .sound])
        // The system took no reminder before the answer.
        await refresh()
        return await permission()
    }

    /// Whether the user lets the app notify. Reading it asks for nothing.
    public func permission() async -> PermissionState {
        switch await centre.authorizationStatus() {
        case .notDetermined: .undetermined
        case .denied: .denied
        default: .granted
        }
    }

    private func match() async {
        // Read before the clock is, so nothing held here came due later than the plan knows.
        let pending = await centre.pendingNotificationRequests()
        let delivered = await centre.deliveredRequests()
        let doses: [ScheduledDose]
        do {
            doses = try await schedules.storage.database.read { [schedules] in try schedules.all(in: $0) }
        } catch {
            let error = error as NSError
            log.error("reminder_read_failed", .code("\(error.domain).\(error.code)"))
            return
        }
        let (now, zone, settings) = (schedules.now(), schedules.zone(), schedules.settings.read())

        let plan = ReminderPlan.make(
            schedules: doses, interval: settings.reminderInterval.rawValue, repeats: settings.reminderRepeats.rawValue, now: now, zone: zone
        )
        let planned = Set(plan.map(\.identifier))
        centre.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { !planned.contains($0) })
        // One with other units or another time has the same identifier, and is replaced.
        let held = pending.compactMap(PlannedReminder.init)
        var refused = 0
        for reminder in plan where !held.contains(reminder) {
            do { try await centre.add(reminder.request) } catch { refused += 1 }
        }
        if refused > 0 { log.error("reminder_add_failed", .count(refused)) }

        let ended = delivered.filter { request in
            guard let (schedule, dueDay) = PlannedReminder.occurrence(of: request) else { return true }
            let due = doses.first { $0.id == schedule }.flatMap { ScheduleClock.outstanding($0, now: now, zone: zone)?.due }
            return due.map { ScheduleClock.day(of: $0, zone: zone) } != dueDay
        }
        centre.removeDeliveredNotifications(withIdentifiers: ended.map(\.identifier))
        log.info("reminders_refreshed", .named("pending", .count(plan.count - refused)), .named("delivered_removed", .count(ended.count)))
    }
}

/// What the user chose on a reminder, and the occurrence it was for (12.4).
public struct ReminderResponse: Equatable, Sendable {
    public enum Action: String, Sendable {
        case log, adjust
        /// The notification itself was tapped.
        case open
    }

    public let action: Action
    public let schedule: UUID
    public let dueDay: String

    /// Nil for a notification that is no reminder, and for an action a reminder does not offer.
    public init?(action identifier: String, request: UNNotificationRequest) {
        let action = identifier == UNNotificationDefaultActionIdentifier ? .open : Action(rawValue: identifier)
        guard let action, let (schedule, dueDay) = PlannedReminder.occurrence(of: request) else { return nil }
        self.action = action
        self.schedule = schedule
        self.dueDay = dueDay
    }

    /// The actions of a reminder, registered with the system at each launch. `Log` runs with the app
    /// not opened, and `Adjust` opens it.
    public static var category: UNNotificationCategory {
        UNNotificationCategory(
            identifier: PlannedReminder.category,
            actions: [
                UNNotificationAction(identifier: Action.log.rawValue, title: "Log"),
                UNNotificationAction(identifier: Action.adjust.rawValue, title: "Adjust", options: .foreground),
            ],
            intentIdentifiers: []
        )
    }
}

/// Does what the user chose on a reminder.
public struct ReminderActions: Sendable {
    private let schedules: ScheduledDoseStore?
    private let reminders: ReminderScheduler?
    private let adjust: @MainActor @Sendable (Occurrence?) -> Void
    private let openHome: @MainActor @Sendable () -> Void
    private let log: Log

    /// `schedules` and `reminders` are nil where the database could not be opened, as before the
    /// first unlock after a restart. `adjust` opens the insulin sheet for an occurrence, or for none
    /// where the scheduled dose is no longer stored.
    public init(
        schedules: ScheduledDoseStore?, reminders: ReminderScheduler?, adjust: @escaping @MainActor @Sendable (Occurrence?) -> Void,
        openHome: @escaping @MainActor @Sendable () -> Void, log: Log = Log(category: "dosing")
    ) {
        self.schedules = schedules
        self.reminders = reminders
        self.adjust = adjust
        self.openHome = openHome
        self.log = log
    }

    /// Returns when the write and the refresh after it are done. The system can then stop the app again.
    public func handle(_ response: ReminderResponse) async {
        let occurrence = schedules.flatMap { schedules in
            schedules.all().first { $0.id == response.schedule }
                .flatMap { ScheduleClock.occurrence(of: $0, on: response.dueDay, zone: schedules.zone()) }
        }
        switch response.action {
        case .log:
            await logDose(for: occurrence)
        case .adjust:
            say(.adjust, written: false)
            await adjust(occurrence)
        case .open:
            say(.open, written: false)
            await openHome()
        }
    }

    /// Where the occurrence has ended nothing is written (11.5). Where the write fails, the reminders
    /// still to come are left to come (12.5).
    private func logDose(for occurrence: Occurrence?) async {
        var written = false
        do {
            if let schedules, let occurrence { written = try schedules.log(occurrence, at: schedules.now()) }
        } catch {
            let error = error as NSError
            log.error("reminder_action", Self.action(.log), Self.written(false), .code("\(error.domain).\(error.code)"))
            return
        }
        say(.log, written: written)
        await reminders?.refresh()
    }

    private func say(_ action: ReminderResponse.Action, written: Bool) {
        log.info("reminder_action", Self.action(action), Self.written(written))
    }

    private static func action(_ action: ReminderResponse.Action) -> LogField {
        .named("action", .code(action.rawValue))
    }

    /// Whether a dose was written, as 1 or 0.
    private static func written(_ written: Bool) -> LogField {
        .named("written", .count(written ? 1 : 0))
    }
}
