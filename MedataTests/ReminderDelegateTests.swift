import Dosing
import Foundation
@testable import Medata
import Navigation
import Platform
import Records
import Testing
import UserNotifications

/// What a reminder's `Adjust` and tap do in the app (dosing 12.4). What `Log` writes and what a
/// refresh schedules are the package's tests.
@MainActor
struct ReminderDelegateTests {
    /// A centre with nothing pending or delivered; neither action here reaches it.
    private struct EmptyCentre: NotificationCentre {
        func authorizationStatus() async -> UNAuthorizationStatus { .authorized }
        func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool { true }
        func pendingNotificationRequests() async -> [UNNotificationRequest] { [] }
        func add(_ request: UNNotificationRequest) async throws {}
        func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {}
        func deliveredIdentifiers() async -> [String] { [] }
        func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {}
    }

    private let fixture: EntryFixture
    private let router = AppRouter()
    private let prefill = EntryPrefill()
    private let actions: ReminderActions
    private let dose: ScheduledDose
    private let suite = "ReminderDelegateTests-\(UUID())"

    init() throws {
        fixture = try EntryFixture()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        // The store's clock is read off the main actor, so it is a plain instant: 08:00 UTC.
        let now = EntryFixture.start
        let store = ScheduledDoseStore(
            storage: fixture.storage, log: fixture.log, settings: InsulinSettingsStore(defaults: defaults), defaults: defaults,
            now: { now }, zone: { .gmt }
        )
        dose = try #require(store.all().first)
        actions = ReminderDelegate.actions(
            scheduler: ReminderScheduler(centre: EmptyCentre(), schedules: store), router: router, prefill: prefill
        )
    }

    @Test
    func adjustSetsThePrefillAndOpensTheInsulinMode() async throws {
        await actions.handle(ReminderResponse(action: ReminderActions.adjust, schedule: dose.id, dueDay: "20270115"))
        // The seeded dose is due at 07:30.
        let due = EntryFixture.start - 30 * 60
        #expect(prefill.insulin == .adjust(Occurrence(schedule: dose.id, due: due)))
        #expect(router.surfaces == [.entry(.insulin)])
        #expect(try fixture.events(.insulin).isEmpty)
    }

    @Test
    func adjustWaitsForASurfaceThatHoldsWork() async {
        router.open(.capture)
        router.setHoldsWork(true, for: .capture)
        await actions.handle(ReminderResponse(action: ReminderActions.adjust, schedule: dose.id, dueDay: "20270115"))
        #expect(router.surfaces == [.capture])
        router.didDismiss(.capture)
        #expect(router.surfaces == [.entry(.insulin)])
        #expect(prefill.insulin != nil)
    }

    @Test
    func tappingTheNotificationSelectsHome() async {
        router.select(.records)
        await actions.handle(ReminderResponse(action: UNNotificationDefaultActionIdentifier, schedule: dose.id, dueDay: "20270115"))
        #expect(router.tab == .home)
        #expect(router.surfaces.isEmpty)
        #expect(prefill.insulin == nil)
    }
}
