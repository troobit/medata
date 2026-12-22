import Foundation
import GRDB
import Platform
import Records
import Testing
import UserNotifications
@testable import Dosing

/// A value behind a lock. `Mutex` cannot hold a `UNNotificationRequest`, which is not `Sendable`
/// and would have to be sent out of it.
final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()

    init(_ value: Value) {
        self.value = value
    }

    func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        try lock.withLock { try body(&value) }
    }
}

/// A notification centre in memory: what is pending and delivered, and every call made.
final class FakeCentre: NotificationCentre {
    struct State {
        var status = UNAuthorizationStatus.authorized
        /// What the user answers to the permission request.
        var grants = true
        var asked = 0
        var pending: [UNNotificationRequest] = []
        var delivered: [String] = []
        /// The identifiers given to `add`, in order, refused ones included.
        var added: [String] = []
        var removedPending: [String] = []
        var removedDelivered: [String] = []
        /// How many of the next adds throw.
        var refusals = 0
    }

    struct Refused: Error {}

    let state = Locked(State())

    var pendingIdentifiers: [String] { state.withLock { $0.pending.map(\.identifier).sorted() } }
    var added: [String] { state.withLock { $0.added } }
    var delivered: [String] { state.withLock { $0.delivered } }

    func request(_ identifier: String) -> UNNotificationRequest? {
        state.withLock { state in state.pending.first { $0.identifier == identifier } }
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        state.withLock { $0.status }
    }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        state.withLock { state in
            state.asked += 1
            state.status = state.grants ? .authorized : .denied
            return state.grants
        }
    }

    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        state.withLock { $0.pending }
    }

    func add(_ request: UNNotificationRequest) async throws {
        try state.withLock { state in
            state.added.append(request.identifier)
            guard state.refusals == 0 else {
                state.refusals -= 1
                throw Refused()
            }
            state.pending.removeAll { $0.identifier == request.identifier }
            state.pending.append(request)
        }
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        state.withLock { state in
            state.removedPending += identifiers
            state.pending.removeAll { identifiers.contains($0.identifier) }
        }
    }

    func deliveredIdentifiers() async -> [String] {
        state.withLock { $0.delivered }
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        state.withLock { state in
            state.removedDelivered += identifiers
            state.delivered.removeAll { identifiers.contains($0) }
        }
    }
}

/// Refreshing the reminders, the permission request and the notification's actions (11.5, 12.1,
/// 12.3 to 12.5, 12.7, 12.8). The seeded 07:30 dose is switched on at 08:00 on 2027-01-15 in
/// Dublin; the reminder settings are the starting ones, 30 minutes and 4 repeats.
@MainActor
struct ReminderSchedulerTests {
    private let fixture: ScheduleFixture
    private let store: ScheduledDoseStore
    private let centre = FakeCentre()
    private let lines = Box<[String]>([])
    private let scheduler: ReminderScheduler
    private let dose: ScheduledDose
    /// What the `Adjust` and tap closures were called with.
    private let adjusted = Box<[Occurrence]>([])
    private let homes = Box(0)
    private let actions: ReminderActions

    init() throws {
        fixture = try ScheduleFixture()
        store = fixture.makeStore()
        let lines = lines, adjusted = adjusted, homes = homes
        scheduler = ReminderScheduler(
            centre: centre, schedules: store, log: Log(category: "dosing") { _, line in lines.value.append(line) }
        )
        actions = ReminderActions(scheduler: scheduler, adjust: { adjusted.value.append($0) }, openHome: { homes.value += 1 })
        var dose = try #require(store.all().first)
        dose.isOn = true
        try store.update(dose)
        self.dose = dose
    }

    private func identifier(_ day: String, _ repeatNumber: Int) -> String {
        "dose.\(dose.id.uuidString).\(day).\(repeatNumber)"
    }

    /// The five reminders of the occurrence due on a day.
    private func reminders(_ day: String) -> [String] {
        (0...4).map { identifier(day, $0) }
    }

    /// The occurrence due at 07:30 on 2027-01-16, with the clock at 08:10 that day.
    private func outstanding() -> Occurrence {
        fixture.clock.value = utc(1, 8, 10)
        return Occurrence(schedule: dose.id, due: utc(1, 7, 30))
    }

    private func response(_ action: String, day: String = "20270116") -> ReminderResponse {
        ReminderResponse(action: action, schedule: dose.id, dueDay: day)
    }

    // MARK: Refresh (12.1, 12.3)

    @Test
    func refreshAddsThePlansRequests() async {
        await scheduler.refresh()
        let days = (16...22).map { "202701\($0)" }
        #expect(centre.pendingIdentifiers == days.flatMap(reminders).sorted())
        #expect(centre.added.count == 35)
    }

    @Test
    func aSecondRefreshAddsAndRemovesNothing() async {
        await scheduler.refresh()
        await scheduler.refresh()
        #expect(centre.added.count == 35)
        #expect(centre.state.withLock { $0.removedPending.isEmpty && $0.removedDelivered.isEmpty })
    }

    @Test
    func refreshAddsOnlyWhatIsMissing() async {
        await scheduler.refresh()
        centre.removePendingNotificationRequests(withIdentifiers: [identifier("20270118", 2)])
        await scheduler.refresh()
        #expect(centre.added.count == 36)
        #expect(centre.added.last == identifier("20270118", 2))
    }

    @Test
    func refreshRemovesPendingRequestsThatAreNotInThePlan() async throws {
        await scheduler.refresh()
        // A day on, the 16th's reminders are past and the 23rd's are new.
        fixture.clock.value = utc(1, 12)
        var stale = dose
        stale.isOn = false
        try store.update(stale)
        await scheduler.refresh()
        #expect(centre.pendingIdentifiers.isEmpty)
        #expect(centre.state.withLock { $0.removedPending.count } == 35)
    }

    @Test
    func refreshReplacesARequestWhoseScheduleChanged() async throws {
        await scheduler.refresh()
        var changed = dose
        changed.units = 12
        try store.update(changed)
        await scheduler.refresh()
        #expect(centre.added.count == 70)
        #expect(centre.pendingIdentifiers.count == 35)
        #expect(centre.request(identifier("20270116", 0))?.content.title == "12 U basal")
    }

    @Test
    func refreshRemovesDeliveredNotificationsOfAnEndedOccurrenceAndLeavesTheRest() async throws {
        let occurrence = outstanding()
        let delivered = [identifier("20270116", 0), identifier("20270116", 1)]
        let old = [identifier("20270115", 4), "dose.\(id(9).uuidString).20270116.0"]
        centre.state.withLock { $0.delivered = delivered + old }

        await scheduler.refresh()
        #expect(centre.delivered == delivered)
        #expect(Array(centre.pendingIdentifiers.prefix(3)) == [2, 3, 4].map { identifier("20270116", $0) })

        #expect(try store.log(occurrence, at: fixture.clock.value))
        await scheduler.refresh()
        #expect(centre.delivered.isEmpty)
        #expect(!centre.pendingIdentifiers.contains { $0.contains(".20270116.") })
        #expect(centre.pendingIdentifiers.count == 35)
    }

    @Test
    func anOccurrenceOnlyALinkRowMarksLoggedHasNoReminders() async throws {
        let occurrence = outstanding()
        // As where the app stopped after the dose was written and before the schedule was told.
        let before = fixture.defaults.string(forKey: ScheduledDoseStore.key)
        #expect(try store.log(occurrence, at: fixture.clock.value))
        fixture.defaults.set(before, forKey: ScheduledDoseStore.key)
        centre.state.withLock { $0.delivered = [identifier("20270116", 0)] }

        await scheduler.refresh()
        #expect(!centre.pendingIdentifiers.contains { $0.contains(".20270116.") })
        #expect(centre.delivered.isEmpty)
    }

    @Test
    func aChangeOfIntervalOrRepeatCountIsReadAtTheNextRefresh() async throws {
        await scheduler.refresh()
        try fixture.settings.set(\.repeats, to: 1)
        try fixture.settings.set(\.reminderInterval, to: 60)
        await scheduler.refresh()
        #expect(centre.pendingIdentifiers.count == 14)
        let trigger = try #require(centre.request(identifier("20270116", 1))?.trigger as? UNCalendarNotificationTrigger)
        #expect(trigger.dateComponents.hour == 8)
        #expect(trigger.dateComponents.minute == 30)
    }

    // MARK: The request (12.1, 12.7)

    @Test
    func aRequestHasATitleTheDefaultSoundTheCategoryAndItsOccurrenceAndNothingElse() async throws {
        await scheduler.refresh()
        let request = try #require(centre.request(identifier("20270116", 1)))
        let content = request.content
        #expect(content.title == "15 U basal")
        #expect(content.sound == UNNotificationSound.default)
        #expect(content.categoryIdentifier == "scheduledDose")
        #expect(content.userInfo as? [String: String] == ["schedule": dose.id.uuidString, "dueDay": "20270116"])
        #expect(content.body.isEmpty)
        #expect(content.subtitle.isEmpty)
        #expect(content.badge == nil)
        #expect(content.interruptionLevel == .active)
        #expect(content.attachments.isEmpty)
        #expect(content.threadIdentifier.isEmpty)

        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(!trigger.repeats)
        #expect(trigger.dateComponents == DateComponents(year: 2027, month: 1, day: 16, hour: 8, minute: 0))
        #expect(trigger.dateComponents.timeZone == nil)
    }

    @Test
    func theCategoryOffersLogWithoutOpeningTheAppAndAdjustOpeningIt() {
        let category = ReminderScheduler.category
        #expect(category.identifier == "scheduledDose")
        #expect(category.actions.map(\.title) == ["Log", "Adjust"])
        #expect(category.actions.map(\.identifier) == [ReminderActions.log, ReminderActions.adjust])
        #expect(category.actions.map(\.options) == [[], [.foreground]])
    }

    // MARK: A failed add

    @Test
    func aFailedAddIsLoggedWithACountAndTriedAgainAtTheNextRefresh() async {
        centre.state.withLock { $0.refusals = 3 }
        await scheduler.refresh()
        #expect(lines.value == ["event=reminder_add_failed count=3", "event=reminders_refreshed pending=32 delivered_removed=0"])
        #expect(centre.pendingIdentifiers.count == 32)

        await scheduler.refresh()
        #expect(lines.value.last == "event=reminders_refreshed pending=35 delivered_removed=0")
        #expect(lines.value.count == 3)
        #expect(centre.pendingIdentifiers.count == 35)
    }

    // MARK: Log (11.5, 12.4, 12.5)

    @Test
    func logOnTheOutstandingOccurrenceWritesOneDoseTimedAtTheClockAndRefreshes() async throws {
        let occurrence = outstanding()
        await scheduler.refresh()
        centre.state.withLock { $0.delivered = [identifier("20270116", 0), identifier("20270116", 1)] }

        await actions.handle(response(ReminderActions.log))
        let doses = try fixture.doses()
        #expect(doses.count == 1)
        #expect(doses.first?.time == utc(1, 8, 10))
        #expect(doses.first?.value == 15)
        #expect(try fixture.links().map(\.due) == [occurrence.due])
        #expect(try fixture.outstanding(store).isEmpty)
        #expect(centre.delivered.isEmpty)
        #expect(!centre.pendingIdentifiers.contains { $0.contains(".20270116.") })
        #expect(adjusted.value.isEmpty)
        #expect(homes.value == 0)
    }

    @Test
    func logOnAnEndedOccurrenceWritesNothing() async throws {
        _ = outstanding()
        // Yesterday's notification, still in Notification Centre.
        centre.state.withLock { $0.delivered = [identifier("20270115", 0)] }
        await actions.handle(response(ReminderActions.log, day: "20270115"))
        #expect(try fixture.doses().isEmpty)
        #expect(try fixture.outstanding(store).count == 1)
        #expect(centre.delivered.isEmpty)

        await actions.handle(response(ReminderActions.log))
        await actions.handle(response(ReminderActions.log))
        #expect(try fixture.doses().count == 1)
    }

    @Test
    func logForAScheduleThatIsGoneOrADayThatCannotBeReadWritesNothing() async throws {
        _ = outstanding()
        await actions.handle(response(ReminderActions.log, day: "tomorrow"))
        await actions.handle(ReminderResponse(action: ReminderActions.log, schedule: id(9), dueDay: "20270116"))
        #expect(try fixture.doses().isEmpty)
    }

    @Test
    func whenTheWriteBehindLogThrowsThePendingSetIsUnchanged() async throws {
        _ = outstanding()
        await scheduler.refresh()
        centre.state.withLock { $0.delivered = [identifier("20270116", 0)] }
        let pending = centre.pendingIdentifiers
        let added = centre.added.count
        try await fixture.storage.database.write { db in
            try db.execute(sql: "CREATE TRIGGER forced BEFORE INSERT ON insulin_schedule_link BEGIN SELECT RAISE(ABORT, 'forced'); END")
        }

        await actions.handle(response(ReminderActions.log))
        #expect(try fixture.doses().isEmpty)
        #expect(try fixture.outstanding(store).count == 1)
        #expect(centre.pendingIdentifiers == pending)
        #expect(Array(pending.prefix(3)) == [2, 3, 4].map { identifier("20270116", $0) })
        #expect(centre.added.count == added)
        #expect(centre.delivered == [identifier("20270116", 0)])
        #expect(centre.state.withLock { $0.removedPending.isEmpty && $0.removedDelivered.isEmpty })
    }

    @Test
    func logFollowsTheScheduleThroughAChangeOfZone() async throws {
        _ = outstanding()
        // 07:30 on the 16th in Auckland was 18:30 UTC on the 15th.
        fixture.zone.value = try #require(TimeZone(identifier: "Pacific/Auckland"))
        await actions.handle(response(ReminderActions.log))
        #expect(try fixture.links().map(\.due) == [utc(0, 18, 30)])
    }

    // MARK: Adjust and the tap (12.4)

    @Test
    func adjustHandsOverTheOccurrenceAndWritesNothing() async throws {
        let occurrence = outstanding()
        await actions.handle(response(ReminderActions.adjust))
        #expect(adjusted.value == [occurrence])
        #expect(homes.value == 0)
        #expect(try fixture.doses().isEmpty)
        #expect(centre.added.isEmpty)
    }

    @Test
    func theDefaultActionOpensHomeAndDismissalDoesNothing() async throws {
        _ = outstanding()
        await actions.handle(response(UNNotificationDefaultActionIdentifier))
        #expect(homes.value == 1)
        await actions.handle(response(UNNotificationDismissActionIdentifier))
        #expect(homes.value == 1)
        #expect(adjusted.value.isEmpty)
        #expect(try fixture.doses().isEmpty)
    }

    @Test
    func aResponseIsReadFromTheActionAndTheRequestsUserInfo() async throws {
        await scheduler.refresh()
        let userInfo = try #require(centre.request(identifier("20270116", 0))?.content.userInfo)
        #expect(ReminderResponse(action: ReminderActions.log, userInfo: userInfo) == response(ReminderActions.log))
        #expect(ReminderResponse(action: ReminderActions.log, userInfo: [:]) == nil)
        #expect(ReminderResponse(action: ReminderActions.log, userInfo: ["schedule": "x", "dueDay": "20270116"]) == nil)
    }

    // MARK: Permission (12.8)

    @Test
    func permissionIsAskedForOnlyWhileUndetermined() async {
        centre.state.withLock { $0.status = .notDetermined }
        #expect(await scheduler.permission() == .undetermined)
        #expect(await scheduler.requestPermissionIfUndetermined() == .granted)
        #expect(centre.state.withLock { $0.asked } == 1)
        // Requests added before access was given fail, so the grant refreshes.
        #expect(centre.pendingIdentifiers.count == 35)

        #expect(await scheduler.requestPermissionIfUndetermined() == .granted)
        centre.state.withLock { $0.status = .denied }
        #expect(await scheduler.requestPermissionIfUndetermined() == .denied)
        #expect(centre.state.withLock { $0.asked } == 1)
    }

    @Test
    func aRefusedRequestReadsAsDenied() async {
        centre.state.withLock { state in
            state.status = .notDetermined
            state.grants = false
        }
        #expect(await scheduler.requestPermissionIfUndetermined() == .denied)
        #expect(centre.state.withLock { $0.asked } == 1)
        #expect(centre.added.isEmpty)
    }

    // MARK: Log lines

    @Test
    func eachRefreshLogsOneLineWithWhatIsPendingAndWhatDeliveredItRemoved() async {
        await scheduler.refresh()
        #expect(lines.value == ["event=reminders_refreshed pending=35 delivered_removed=0"])

        // A notification of an occurrence that has ended, still in Notification Centre.
        centre.state.withLock { $0.delivered = [identifier("20270114", 0)] }
        await scheduler.refresh()
        #expect(lines.value.count == 2)
        #expect(lines.value.last == "event=reminders_refreshed pending=35 delivered_removed=1")
    }

    @Test
    func eachResponseLogsOneActionLineWithWhetherItWrote() async throws {
        _ = outstanding()
        await actions.handle(response(ReminderActions.log))
        await actions.handle(response(ReminderActions.log))
        await actions.handle(response(ReminderActions.adjust))
        await actions.handle(response(UNNotificationDefaultActionIdentifier))
        await actions.handle(response(UNNotificationDismissActionIdentifier))
        #expect(lines.value.filter { $0.hasPrefix("event=reminder_action") } == [
            "event=reminder_action action=log written=1", "event=reminder_action action=log written=0",
            "event=reminder_action action=adjust written=0", "event=reminder_action action=open written=0",
        ])
    }

    @Test
    func aLogThatThrowsLogsItsCodeAndNoRefresh() async throws {
        _ = outstanding()
        try await fixture.storage.database.write { db in
            try db.execute(sql: "CREATE TRIGGER forced BEFORE INSERT ON insulin_schedule_link BEGIN SELECT RAISE(ABORT, 'forced'); END")
        }
        await actions.handle(response(ReminderActions.log))
        #expect(lines.value.count == 1)
        #expect(lines.value.first?.wholeMatch(of: /event=reminder_action action=log written=0 code=[A-Za-z.]+[0-9]+/) != nil, "\(lines.value)")
    }

    @Test
    func thePermissionRequestIsLoggedOnceWhenItIsMade() async {
        centre.state.withLock { $0.status = .notDetermined }
        _ = await scheduler.requestPermissionIfUndetermined()
        _ = await scheduler.requestPermissionIfUndetermined()
        #expect(lines.value.filter { $0 == "event=notification_permission_requested" }.count == 1)
    }

    // MARK: The store's after-change closure

    @Test
    func aStoreGivenAnotherAfterChangeClosureCallsItAndSharesTheStoredDoses() throws {
        let calls = Box(0)
        let notifying = store.notifying { calls.value += 1 }
        let before = fixture.changes.value
        var changed = dose
        changed.units = 9
        try notifying.update(changed)
        #expect(calls.value == 1)
        #expect(fixture.changes.value == before)
        #expect(store.all().first?.units == 9)
    }
}
