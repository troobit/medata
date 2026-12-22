import Dosing
import Foundation
@testable import Medata
import Platform
import Records
import Synchronization
import Testing
import UserNotifications

/// The model behind Insulin settings (dosing 10.3, 10.4, 11.1, 12.8, 14.1): what typed text
/// becomes, that a refused value leaves the setting as it was, and when access is asked for.
@MainActor
struct InsulinSettingsModelTests {
    /// A centre that counts the requests for access and answers each with a refusal.
    private final class Centre: NotificationCentre {
        private let state: Mutex<(status: UNAuthorizationStatus, requests: Int)>

        init(_ status: UNAuthorizationStatus) {
            state = Mutex((status, 0))
        }

        var requests: Int { state.withLock { $0.requests } }

        func authorizationStatus() async -> UNAuthorizationStatus { state.withLock { $0.status } }
        func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
            state.withLock { $0 = (.denied, $0.requests + 1) }
            return false
        }
        func pendingNotificationRequests() async -> [UNNotificationRequest] { [] }
        func add(_ request: UNNotificationRequest) async throws {}
        func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {}
        func deliveredIdentifiers() async -> [String] { [] }
        func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {}
    }

    private let fixture: EntryFixture
    private let store: InsulinSettingsStore
    private let schedules: ScheduledDoseStore
    private let suite = "InsulinSettingsModelTests-\(UUID())"

    init() throws {
        fixture = try EntryFixture()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        store = InsulinSettingsStore(defaults: defaults)
        let now = EntryFixture.start
        schedules = ScheduledDoseStore(
            storage: fixture.storage, log: fixture.log, settings: store, defaults: defaults, now: { now }, zone: { .gmt }
        )
    }

    private func model(_ status: UNAuthorizationStatus = .authorized) -> (InsulinSettingsModel, Centre) {
        let centre = Centre(status)
        return (InsulinSettingsModel(settings: store, schedules: schedules, reminders: ReminderScheduler(centre: centre, schedules: schedules)), centre)
    }

    // MARK: Text

    @Test(arguments: [("5", 50), ("5.0", 50), ("5,5", 55), ("0.1", 1), ("12.", 120)])
    func aNumberWithAtMostOneDecimalPlaceIsItsTenths(text: String, raw: Int) {
        #expect(InsulinSettingsModel.tenths(text) == Tenths(raw: raw))
    }

    @Test(arguments: ["", "5.25", "five", "-5", "5.5.5", ".5"])
    func otherTextIsNoValue(text: String) {
        #expect(InsulinSettingsModel.tenths(text) == nil)
    }

    @Test(arguments: [("7:30", 450), ("07:30", 450), ("0730", 450), ("730", 450), ("23.59", 1439), ("00:00", 0)])
    func aTimeOfDayIsItsMinute(text: String, minute: Int) {
        #expect(InsulinSettingsModel.minuteOfDay(text) == minute)
        #expect(InsulinSettingsModel.minuteOfDay(InsulinSettingsModel.timeText(minute)) == minute)
    }

    @Test(arguments: ["", "24:00", "7:60", "7", "07:30:00", "7-30"])
    func otherTextIsNoTimeOfDay(text: String) {
        #expect(InsulinSettingsModel.minuteOfDay(text) == nil)
    }

    @Test func theRatioAsUnitsPerTenGrams() {
        #expect(InsulinSettingsModel.perTenGrams(Tenths(raw: 50)) == "= 2.0 U per 10 g")
        #expect(InsulinSettingsModel.perTenGrams(Tenths(raw: 100)) == "= 1.0 U per 10 g")
        #expect(InsulinSettingsModel.perTenGrams(Tenths(raw: 80)) == "= 1.3 U per 10 g")
    }

    // MARK: Settings

    @Test func aValueInRangeIsStoredAndOneOutsideItLeavesTheSettingAsItWas() {
        let (model, _) = model()

        model.setRatio(.breakfast, "7.5")
        model.setRatio(.breakfast, "70")
        model.setRatio(.breakfast, "")
        model.setProduct(.bolus, "NovoRapid")
        model.setProduct(.bolus, "")
        model.setReduction(.run, "25")
        model.setReduction(.run, "101")
        model.setLookback(73)
        model.setReminderInterval(45)
        model.setRepeats(13)

        #expect(model.settings == store.read())
        #expect(store.read().ratios == [.breakfast: Ratio(Tenths(raw: 75))])
        #expect(store.read().bolusProduct.raw == "NovoRapid")
        #expect(store.read()[reduction: .run].raw == 25)
        #expect(store.read().lookback.raw == 36)
        #expect(store.read().reminderInterval.raw == 45)
        #expect(store.read().repeats.raw == 4)
    }

    @Test func emptyTextClearsTheTargetASensitivityAndTheUsualMealAndNothingElse() {
        let (model, _) = model()
        model.setTarget("6")
        model.setSensitivity(.lunch, "2.5")
        model.setUsualMealStart("0700")
        model.setUsualMealEnd("9:00")
        model.setUsualMealGrams("40")
        #expect(store.read().target?.raw == Tenths(raw: 60))
        #expect(store.read().sensitivities[.lunch]?.raw == Tenths(raw: 25))
        #expect(store.read().usualMeal == UsualMeal(startMinute: 420, endMinute: 540, grams: 40))

        // Text that is no value changes nothing.
        model.setTarget("12")
        model.setUsualMealGrams("0")
        model.setUsualMealStart("25:00")
        #expect(store.read().target?.raw == Tenths(raw: 60))
        #expect(store.read().usualMeal?.grams == 40)

        model.setTarget("")
        model.setSensitivity(.lunch, " ")
        model.setUsualMealGrams("")
        #expect(model.settings.target == nil)
        #expect(model.settings.sensitivities.isEmpty)
        #expect(model.settings.usualMeal == nil, "off without all three")
        #expect(model.settings.usualMealStart?.raw == 420)

        model.clearUsualMeal()
        #expect(store.read().usualMealStart == nil)
        #expect(store.read().usualMealEnd == nil)
    }

    // MARK: Scheduled doses

    @Test func dosesAreAddedUpToFourChangedAndDeleted() throws {
        let (model, _) = model()
        #expect(model.schedules.count == 2)

        model.addSchedule()
        model.addSchedule()
        #expect(!model.canAddSchedule)
        model.addSchedule()
        #expect(schedules.all().count == 4)
        #expect(model.schedules.last.map { [$0.minuteOfDay, $0.units] } == [720, 15])
        #expect(model.schedules.last?.isOn == false)

        var changed = try #require(model.schedules.first)
        changed.units = 61
        model.update(changed)
        #expect(model.schedules.first?.units == 15, "outside 1 to 60: as it was")
        changed.units = 12
        changed.kind = .bolus
        changed.minuteOfDay = 8 * 60
        model.update(changed)
        #expect(schedules.all().first.map { [$0.minuteOfDay, $0.units] } == [480, 12])
        #expect(schedules.all().first?.kind == .bolus)

        model.deleteSchedule(changed.id)
        #expect(model.schedules.count == 3)
        #expect(model.canAddSchedule)
    }

    // MARK: Notification access (12.8)

    @Test func accessIsAskedForAtTheFirstSwitchOnAndNotOnReadingOrAnyOtherChange() async throws {
        let (model, centre) = model(.notDetermined)
        await model.refresh()
        #expect(model.permission == .undetermined)
        var dose = try #require(model.schedules.first)
        dose.units = 12
        model.update(dose)
        try await Task.sleep(for: .milliseconds(50))
        #expect(centre.requests == 0)

        dose.isOn = true
        model.update(dose)

        for _ in 0..<200 where model.permission != .denied {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(centre.requests == 1)
        #expect(model.permission == .denied)
        #expect(schedules.all().first?.isOn == true, "on whatever the answer")

        // Switching another on asks nothing more: access is no longer undetermined.
        var second = try #require(model.schedules.last)
        second.isOn = true
        model.update(second)
        try await Task.sleep(for: .milliseconds(50))
        #expect(centre.requests == 1)
    }
}
