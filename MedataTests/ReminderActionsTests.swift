@testable import Dosing
import Foundation
@testable import Medata
import Navigation
import Testing
import UserNotifications

/// Where a reminder's actions take the app (dosing 12.4). What `Log` writes, and the notifications
/// themselves, are `ReminderSchedulerTests`' in the package. The clock is 08:00 UTC on 2027-01-15.
@MainActor
struct ReminderActionsTests {
    private let fixture: EntryFixture
    private let prefill = EntryPrefill()
    private let router = AppRouter()
    private let dose = ScheduledDose(minuteOfDay: 19 * 60 + 30, units: 15, kind: .basal, isOn: true)

    init() throws {
        fixture = try EntryFixture()
        fixture.schedules.all().map(\.id).forEach(fixture.schedules.delete)
        try fixture.schedules.add(dose)
    }

    /// The occurrence the first reminder is for.
    private var occurrence: Occurrence {
        Occurrence(schedule: dose.id, due: ScheduleClock.nextDue(after: EntryFixture.start, minuteOfDay: dose.minuteOfDay, zone: .current))
    }

    /// Chooses `action` on the first reminder.
    private func choose(_ action: String) async throws {
        let reminder = try #require(ReminderPlan.make(schedules: [dose], interval: 30, repeats: 0, now: occurrence.due - 1, zone: .current).first)
        let response = try #require(ReminderResponse(action: action, request: reminder.request))
        await ReminderActions(schedules: fixture.schedules, reminders: nil, prefill: prefill, router: router).handle(response)
    }

    @Test func adjustOpensTheInsulinModeForTheOccurrence() async throws {
        try await choose("adjust")
        #expect(prefill.insulin == .adjust(occurrence))
        #expect(router.surfaces == [.entry(.insulin)])
    }

    @Test func adjustWaitsForAFormThatHoldsTypedInput() async throws {
        router.open(.entry(.glucose))
        router.setHoldsWork(true, for: .entry(.glucose))
        try await choose("adjust")
        #expect(router.surfaces == [.entry(.glucose)])
        #expect(prefill.insulin == .adjust(occurrence))

        router.didDismiss(.entry(.glucose))
        #expect(router.surfaces == [.entry(.insulin)])
    }

    /// The dose was deleted after its notification came.
    @Test func adjustOnADeletedDoseOpensTheInsulinModeAlone() async throws {
        fixture.schedules.delete(dose.id)
        try await choose("adjust")
        #expect(prefill.insulin == nil)
        #expect(router.surfaces == [.entry(.insulin)])
    }

    @Test func theNotificationItselfShowsHome() async throws {
        router.select(.records)
        try await choose(UNNotificationDefaultActionIdentifier)
        #expect(router.tab == .home)
        #expect(router.surfaces.isEmpty)
        #expect(prefill.insulin == nil)
    }
}
