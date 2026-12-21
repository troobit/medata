import Foundation
import Platform
import Records
import Synchronization
import Testing
import UserNotifications
@testable import Dosing

/// The notifications the system holds, kept to the plan, and what the user does with one (dosing
/// 11.5, 12.1, 12.3–12.5, 12.7, 12.8). Everything here is in UTC, from 08:00 on 2027-01-15, with one
/// dose of 15 U basal at 19:30 switched on then, unless a test says otherwise.
final class ReminderSchedulerTests {
    private let suite = "ReminderSchedulerTests-\(UUID())"
    private let database: DosingDatabase
    private let settings: InsulinSettingsStore
    private let clock = TestClock(base)
    private let centre = FakeCentre()
    /// The lines logged.
    private let lines = Lines()
    /// What the actions opened, in order.
    private let opened = Lines()
    private let schedules: ScheduledDoseStore
    private let reminders: ReminderScheduler
    private let dose = scheduled(19, 30)

    /// Text added from any thread.
    private final class Lines: Sendable {
        private let lines = Mutex<[String]>([])
        var all: [String] { lines.withLock { $0 } }
        func add(_ line: String) { lines.withLock { $0.append(line) } }
    }

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        database = try DosingDatabase()
        settings = InsulinSettingsStore(defaults: defaults)
        schedules = ScheduledDoseStore(
            storage: database.storage, log: database.log, settings: settings, defaults: defaults, now: { [clock] in clock.now },
            zone: { [clock] in clock.zone }, diagnostics: Log(category: "dosing") { [lines] _, line in lines.add(line) }
        )
        reminders = ReminderScheduler(schedules: schedules, centre: centre, log: Log(category: "dosing") { [lines] _, line in lines.add(line) })
        schedules.all().map(\.id).forEach(schedules.delete)
        try schedules.add(dose)
        try settings.set(\.reminderRepeats, to: 1)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // MARK: Helpers

    /// The dose's due time, days after the 15th.
    private func due(_ day: Int = 0) -> Occurrence {
        Occurrence(schedule: dose.id, due: at(19, 30, day: day).instant)
    }

    private func change(_ edit: (inout ScheduledDose) -> Void) throws {
        var dose = try #require(schedules.all().first)
        edit(&dose)
        try schedules.update(dose)
    }

    private func doses() throws -> [Event] {
        try database.read { try self.database.log.events(in: [.insulin], from: .distantPast, to: .distantFuture, in: $0) }
    }

    private func outstanding() throws -> Occurrence? {
        let doses = try database.read(schedules.all(in:))
        return doses.first.flatMap { ScheduleClock.outstanding($0, now: clock.now, zone: clock.zone) }
    }

    private func actions(_ schedules: ScheduledDoseStore?) -> ReminderActions {
        ReminderActions(
            schedules: schedules, reminders: schedules.map { _ in reminders },
            adjust: { [opened, clock] in opened.add($0.map { "adjust \(EventText.dateTime($0.due, zone: clock.zone))" } ?? "insulin") },
            openHome: { [opened] in opened.add("home") }, log: Log(category: "dosing") { [lines] _, line in lines.add(line) }
        )
    }

    private func response(_ action: String, day: String = "20270115") throws -> ReminderResponse {
        let reminder = PlannedReminder(identifier: "", fire: DateComponents(), title: "", schedule: dose.id, dueDay: day)
        return try #require(ReminderResponse(action: action, request: reminder.request))
    }

    // MARK: Refresh (12.3, 12.6)

    @Test func refreshAddsWhatThePlanHolds() async throws {
        await reminders.refresh()
        #expect(centre.pending.count == 14, "seven days of two")
        #expect(centre.pending.prefix(3) == [
            "20270115.0 15 U basal at 15 19:30", "20270115.1 15 U basal at 15 20:00", "20270116.0 15 U basal at 16 19:30",
        ])
        #expect(lines.all == ["event=reminders_refreshed pending=14 delivered_removed=0"])
    }

    /// Only what differs is written: a reminder already held is left as it is.
    @Test func refreshLeavesWhatIsAlreadyRight() async throws {
        await reminders.refresh()
        let first = centre.added
        await reminders.refresh()
        #expect(centre.added == first)
        #expect(centre.removed.isEmpty)

        // A day later one day has gone and one has come.
        centre.deliver(through: at(20, 0).instant)
        clock.now = at(8, day: 1).instant
        #expect(try schedules.log(due(), at: clock.now))
        await reminders.refresh()
        #expect(centre.added.count == first.count + 2)
        #expect(centre.pending.count == 14)
        #expect(centre.removed.isEmpty)
    }

    /// The identifiers stay the same, and what they hold does not.
    @Test func aChangedDoseReplacesItsReminders() async throws {
        await reminders.refresh()
        try change { $0.units = 12 }
        await reminders.refresh()
        #expect(centre.pending.first == "20270115.0 12 U basal at 15 19:30")
        #expect(centre.pending.count == 14)

        try change { $0.minuteOfDay = 21 * 60 }
        await reminders.refresh()
        #expect(centre.pending.prefix(2) == ["20270115.0 12 U basal at 15 21:00", "20270115.1 12 U basal at 15 21:30"])
        #expect(centre.pending.count == 14)

        try settings.set(\.reminderInterval, to: 45)
        await reminders.refresh()
        #expect(centre.pending.prefix(2) == ["20270115.0 12 U basal at 15 21:00", "20270115.1 12 U basal at 15 21:45"])
    }

    @Test func refreshRemovesWhatThePlanNoLongerHolds() async throws {
        await reminders.refresh()
        try settings.set(\.reminderRepeats, to: 0)
        await reminders.refresh()
        #expect(centre.pending.count == 7)
        #expect(centre.pending.allSatisfy { $0.contains(".0 ") })

        try change { $0.isOn = false }
        await reminders.refresh()
        #expect(centre.pending.isEmpty)
    }

    /// The occurrence of the 15th is logged at 19:50, between its two reminders. Another dose is
    /// still outstanding, and what it was delivered stays.
    @Test func refreshRemovesTheRemindersOfAnOccurrenceThatEnded() async throws {
        let other = scheduled(19, 0, units: 4, kind: .bolus, id: 302)
        try schedules.add(other)
        await reminders.refresh()
        clock.now = at(19, 50).instant
        centre.deliver(through: clock.now)
        #expect(centre.delivered == ["20270115.0 4 U bolus at 15 19:00", "20270115.0 15 U basal at 15 19:30", "20270115.1 4 U bolus at 15 19:30"])

        await reminders.refresh()
        #expect(centre.delivered.count == 3, "both are outstanding")
        #expect(try schedules.log(due(), at: clock.now))
        await reminders.refresh()
        #expect(centre.delivered == ["20270115.0 4 U bolus at 15 19:00", "20270115.1 4 U bolus at 15 19:30"])
        #expect(centre.pending.first == "20270116.0 4 U bolus at 16 19:00")
    }

    /// An occurrence ends as the next comes due, with nothing done (11.4).
    @Test func refreshRemovesWhatWasDeliveredForTheDayBefore() async throws {
        await reminders.refresh()
        clock.now = at(19, 30, day: 1).instant
        centre.deliver(through: clock.now)
        #expect(centre.delivered.count == 3)
        await reminders.refresh()
        #expect(centre.delivered == ["20270116.0 15 U basal at 16 19:30"])
    }

    /// Several changes at once: the last to be applied is worked out after all of them.
    @Test func refreshesRunOneAfterAnother() async throws {
        await withTaskGroup { group in
            for units in 1...20 {
                try? change { $0.units = units }
                group.addTask { [reminders] in await reminders.refresh() }
            }
        }
        #expect(centre.pending.count == 14)
        #expect(centre.pending.allSatisfy { $0.contains(" 20 U basal") })
        #expect(centre.mostAtOnce == 1)
    }

    @Test func aReminderThatIsRefusedIsCountedAndTriedAgain() async throws {
        centre.refuses = true
        await reminders.refresh()
        #expect(centre.pending.isEmpty)
        #expect(lines.all == ["event=reminder_add_failed count=14", "event=reminders_refreshed pending=0 delivered_removed=0"])

        centre.refuses = false
        await reminders.refresh()
        #expect(centre.pending.count == 14)
        #expect(lines.all.dropFirst(2) == ["event=reminders_refreshed pending=14 delivered_removed=0"])
    }

    @Test func aFailedReadLeavesTheRemindersAsTheyAre() async throws {
        await reminders.refresh()
        let held = centre.pending
        try change { $0.isOn = false }
        try database.storage.database.close()
        await reminders.refresh()
        #expect(centre.pending == held)
        #expect(lines.all.count == 2)
        #expect(lines.all.last?.hasPrefix("event=reminder_read_failed code=") == true)
    }

    /// At launch, and then at each change of the interval or the repeat count.
    @Test @MainActor func runRefreshesAtOnceAndWithEachChangeOfASetting() async throws {
        let running = Task { [reminders] in await reminders.run() }
        try await eventually { centre.pending.count == 14 }
        try settings.set(\.reminderRepeats, to: 2)
        try await eventually { centre.pending.count == 21 }
        running.cancel()
        await running.value
    }

    // MARK: What a notification holds (12.1, 12.7)

    @Test func aNotificationHoldsATitleAndASoundAndNothingElse() throws {
        let reminder = try #require(ReminderPlan.make(schedules: [dose], interval: 30, repeats: 0, now: base, zone: .gmt).first)
        let request = reminder.request
        #expect(request.identifier == reminder.identifier)

        let content = request.content
        #expect(content.title == "15 U basal")
        #expect(content.sound == .default)
        #expect(content.categoryIdentifier == "scheduledDose")
        #expect(content.userInfo as? [String: String] == ["schedule": dose.id.uuidString, "dueDay": "20270115"])
        #expect(content.body.isEmpty)
        #expect(content.subtitle.isEmpty)
        #expect(content.badge == nil)
        #expect(content.interruptionLevel == UNNotificationContent().interruptionLevel, "not set")

        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(!trigger.repeats)
        #expect(trigger.dateComponents == DateComponents(year: 2027, month: 1, day: 15, hour: 19, minute: 30))
        #expect(PlannedReminder(request) == reminder)
    }

    @Test func theCategoryOffersLogInPlaceAndAdjustInTheApp() {
        let category = ReminderResponse.category
        #expect(category.identifier == "scheduledDose")
        #expect(category.actions.map(\.title) == ["Log", "Adjust"])
        #expect(category.actions.map(\.identifier) == ["log", "adjust"])
        #expect(category.actions.map(\.options) == [[], .foreground])
    }

    @Test func aResponseIsReadFromTheNotification() throws {
        #expect(try response("log").action == .log)
        #expect(try response("adjust").action == .adjust)
        #expect(try response(UNNotificationDefaultActionIdentifier).action == .open)
        #expect(try response("log").schedule == dose.id)
        #expect(try response("log").dueDay == "20270115")
        let other = UNNotificationRequest(identifier: "", content: UNNotificationContent(), trigger: nil)
        #expect(ReminderResponse(action: "log", request: other) == nil)
    }

    // MARK: Log (11.5, 12.4, 12.5)

    @Test func logWritesTheDoseAsOfNowAndEndsTheReminders() async throws {
        await reminders.refresh()
        clock.now = at(19, 42).instant
        centre.deliver(through: clock.now)
        await actions(schedules).handle(try response("log"))

        let dose = try #require(try doses().first)
        #expect(try doses().count == 1)
        #expect(dose.time == clock.now)
        #expect(dose.value == 15)
        #expect(dose.kind == "basal")
        #expect(try outstanding() == nil)
        #expect(centre.delivered.isEmpty)
        #expect(centre.pending.first == "20270116.0 15 U basal at 16 19:30")
        #expect(opened.all.isEmpty)
        #expect(lines.all.dropFirst() == [
            "event=occurrence_logged schedule=\(self.dose.id.uuidString)", "event=reminder_action action=log written=1",
            "event=reminders_refreshed pending=14 delivered_removed=1",
        ])
    }

    @Test func logOnAnOccurrenceThatEndedWritesNothing() async throws {
        await reminders.refresh()
        clock.now = at(19, 42).instant
        centre.deliver(through: clock.now)
        #expect(try schedules.log(due(), at: clock.now))

        await actions(schedules).handle(try response("log"))
        #expect(try doses().count == 1)
        #expect(centre.delivered.isEmpty, "it is refreshed all the same")
        #expect(lines.all.suffix(2) == ["event=reminder_action action=log written=0", "event=reminders_refreshed pending=14 delivered_removed=1"])

        // The next day's is due. The day before's is not it.
        clock.now = at(20, 0, day: 1).instant
        await actions(schedules).handle(try response("log"))
        #expect(try doses().count == 1)
        #expect(try outstanding() == due(1))

        // A dose no longer stored.
        schedules.delete(self.dose.id)
        await actions(schedules).handle(try response("log", day: "20270116"))
        #expect(try doses().count == 1)
        #expect(centre.pending.isEmpty)
    }

    @Test func aFailedLogLeavesTheRemindersToCome() async throws {
        await reminders.refresh()
        clock.now = at(19, 42).instant
        centre.deliver(through: clock.now)
        let (held, delivered, added) = (centre.pending, centre.delivered, centre.added)
        try database.write { try $0.execute(sql: "CREATE TRIGGER refuse BEFORE INSERT ON event BEGIN SELECT RAISE(ABORT, 'refused'); END") }

        await actions(schedules).handle(try response("log"))
        #expect(try doses().isEmpty)
        #expect(try outstanding() == due())
        #expect(centre.pending == held)
        #expect(centre.delivered == delivered)
        #expect(centre.added == added)
        #expect(lines.all.count == 2)
        #expect(lines.all.last?.hasPrefix("event=reminder_action action=log written=0 code=") == true)
    }

    /// Before the first unlock after a restart the database cannot be opened, so there is no store.
    @Test func withNoDatabaseLogWritesNothingAndTheRemindersStand() async throws {
        await reminders.refresh()
        let (held, added) = (centre.pending, centre.added)
        await actions(nil).handle(try response("log"))
        #expect(centre.pending == held)
        #expect(centre.added == added)
        #expect(lines.all.last == "event=reminder_action action=log written=0")
    }

    // MARK: Adjust and the notification itself (12.4)

    @Test func adjustOpensTheSheetForTheOccurrence() async throws {
        clock.now = at(19, 42).instant
        let actions = actions(schedules)
        await actions.handle(try response("adjust"))
        // Its occurrence has ended: the sheet still opens for the dose, and a save is matched as any other.
        await actions.handle(try response("adjust", day: "20270114"))
        #expect(opened.all == ["adjust 15 Jan 2027, 19:30", "adjust 14 Jan 2027, 19:30"])

        schedules.delete(dose.id)
        await actions.handle(try response("adjust"))
        #expect(opened.all.last == "insulin")
        #expect(try doses().isEmpty)
        #expect(lines.all == Array(repeating: "event=reminder_action action=adjust written=0", count: 3))
    }

    @Test func theNotificationItselfOpensHome() async throws {
        await actions(schedules).handle(try response(UNNotificationDefaultActionIdentifier))
        #expect(opened.all == ["home"])
        #expect(try doses().isEmpty)
        #expect(lines.all == ["event=reminder_action action=open written=0"])
    }

    // MARK: Permission (12.8)

    @Test func permissionIsAskedForOnlyWhileUndetermined() async throws {
        centre.status = .denied
        #expect(await reminders.requestPermissionIfUndetermined() == .denied)
        centre.status = .authorized
        #expect(await reminders.requestPermissionIfUndetermined() == .granted)
        #expect(centre.asked.isEmpty)
        #expect(lines.all.isEmpty)

        centre.status = .notDetermined
        centre.answer = false
        #expect(await reminders.requestPermissionIfUndetermined() == .denied)
        #expect(centre.asked == [[.alert, .sound]])
        #expect(lines.all.first == "event=notification_permission_requested")
        #expect(await reminders.requestPermissionIfUndetermined() == .denied)
        #expect(lines.all.filter { $0 == "event=notification_permission_requested" }.count == 1)
    }

    /// The dose was switched on before the question was answered, when no reminder could be added.
    @Test func theRemindersAreAddedOnceThePermissionIsGiven() async throws {
        centre.status = .notDetermined
        await reminders.refresh()
        #expect(centre.pending.isEmpty)

        centre.answer = true
        #expect(await reminders.requestPermissionIfUndetermined() == .granted)
        #expect(centre.pending.count == 14)
    }
}

/// The system's notification centre as far as reminders use it. Only what is allowed is kept, and a
/// request with the identifier of one held replaces it.
private final class FakeCentre: NotificationCentre {
    private struct Refused: Error {}

    private struct State {
        var pending: [PlannedReminder] = []
        var delivered: [PlannedReminder] = []
        var added: [String] = []
        var removed: [String] = []
        var status = UNAuthorizationStatus.authorized
        var answer = true
        var asked: [UNAuthorizationOptions] = []
        var refuses = false
        /// Refreshes between their first call here and their last.
        var running = 0
        var mostAtOnce = 0
    }

    private let state = Mutex(State())

    /// `20270115.0 15 U basal at 15 19:30` for each, in the order they fire.
    var pending: [String] { state.withLock { Self.texts($0.pending) } }
    var delivered: [String] { state.withLock { Self.texts($0.delivered) } }
    /// The identifiers of the requests taken, in order.
    var added: [String] { state.withLock { $0.added } }
    /// The identifiers of the pending requests removed, in order.
    var removed: [String] { state.withLock { $0.removed } }
    var asked: [UNAuthorizationOptions] { state.withLock { $0.asked } }
    var mostAtOnce: Int { state.withLock { $0.mostAtOnce } }
    var status: UNAuthorizationStatus {
        get { state.withLock { $0.status } }
        set { state.withLock { $0.status = newValue } }
    }
    /// The user's answer to the question.
    var answer: Bool {
        get { state.withLock { $0.answer } }
        set { state.withLock { $0.answer = newValue } }
    }
    var refuses: Bool {
        get { state.withLock { $0.refuses } }
        set { state.withLock { $0.refuses = newValue } }
    }

    /// Delivers every pending notification due by `instant`, in UTC.
    func deliver(through instant: Date) {
        state.withLock { state in
            state.delivered += state.pending.filter { Self.instant($0) <= instant }
            state.pending.removeAll { Self.instant($0) <= instant }
        }
    }

    private static func instant(_ reminder: PlannedReminder) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: reminder.fire) ?? .distantFuture
    }

    private static func texts(_ reminders: [PlannedReminder]) -> [String] {
        reminders.sorted { (instant($0), $0.identifier) < (instant($1), $1.identifier) }.map { reminder in
            let fire = reminder.fire
            let name = reminder.identifier.split(separator: ".").suffix(2).joined(separator: ".")
            return "\(name) \(reminder.title) at " + String(format: "%d %02d:%02d", fire.day ?? 0, fire.hour ?? 0, fire.minute ?? 0)
        }
    }

    // MARK: NotificationCentre

    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        let held = state.withLock { state in
            state.running += 1
            state.mostAtOnce = max(state.mostAtOnce, state.running)
            return state.pending
        }
        await Task.yield()
        return held.map(\.request)
    }

    func deliveredRequests() async -> [UNNotificationRequest] {
        state.withLock { $0.delivered }.map(\.request)
    }

    func add(_ request: UNNotificationRequest) async throws {
        guard let reminder = PlannedReminder(request) else { throw Refused() }
        try state.withLock { state in
            guard state.status == .authorized, !state.refuses else { throw Refused() }
            state.pending.removeAll { $0.identifier == reminder.identifier }
            state.pending.append(reminder)
            state.added.append(reminder.identifier)
        }
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        state.withLock { state in
            state.pending.removeAll { identifiers.contains($0.identifier) }
            state.removed += identifiers
        }
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        state.withLock { state in
            state.delivered.removeAll { identifiers.contains($0.identifier) }
            state.running -= 1
        }
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        status
    }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        state.withLock { state in
            state.asked.append(options)
            state.status = state.answer ? .authorized : .denied
            return state.answer
        }
    }
}
