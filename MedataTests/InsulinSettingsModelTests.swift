import Dosing
import Foundation
@testable import Medata
import Records
import Synchronization
import Testing
import UserNotifications

/// Insulin settings through its model: what each change stores and what it leaves (dosing 10.4, 11.1,
/// 12.8, 12.9, 14.1). The ranges themselves are `InsulinSettingsTests`' in the package.
@MainActor
struct InsulinSettingsModelTests {
    private let fixture: EntryFixture
    private let centre = Centre()
    private let model: InsulinSettingsModel

    init() throws {
        fixture = try EntryFixture()
        model = InsulinSettingsModel(
            store: fixture.settings, schedules: fixture.schedules, reminders: ReminderScheduler(schedules: fixture.schedules, centre: centre)
        )
    }

    /// A user who refuses to be notified, once asked.
    private nonisolated final class Centre: NotificationCentre {
        private let asked = Mutex(0)
        var timesAsked: Int { asked.withLock { $0 } }

        func pendingNotificationRequests() async -> [UNNotificationRequest] { [] }
        func deliveredRequests() async -> [UNNotificationRequest] { [] }
        func add(_ request: UNNotificationRequest) async throws {}
        func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {}
        func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {}
        func authorizationStatus() async -> UNAuthorizationStatus { timesAsked > 0 ? .denied : .notDetermined }
        func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
            asked.withLock { $0 += 1 }
            return false
        }
    }

    // MARK: Settings (10.4, 14.1)

    @Test func aValueInRangeIsStoredAndShown() {
        #expect(Band.allCases.map { model.ratio(for: $0).rawValue.raw } == [100, 50, 100, 100])
        model.set(\.ratios[.breakfast], to: Tenths(raw: 75))
        #expect(model.ratio(for: .breakfast).rawValue.raw == 75)
        model.set(\.bolusProduct, to: "NovoRapid")
        model.set(\.[reduction: .run], to: 30)
        #expect(model.settings.ratios[.breakfast]?.rawValue.raw == 75)
        #expect(model.settings.bolusProduct.rawValue == "NovoRapid")
        #expect(model.settings[reduction: .run].rawValue == 30)
        #expect(model.settings == fixture.settings.read())
    }

    @Test func aValueOutsideItsRangeOrLeftEmptyKeepsTheOneTheSettingHad() {
        model.set(\.lookback, to: 24)
        model.set(\.target, to: Tenths(raw: 60))
        let held = model.settings

        model.set(\.lookback, to: 73)
        model.set(\.lookback, to: nil)
        model.set(\.bolusProduct, to: "")
        model.set(\.target, to: Tenths(raw: 30))
        #expect(model.settings == held)
        #expect(fixture.settings.read() == held)
    }

    @Test func theTargetASensitivityAndTheUsualMealClear() {
        model.set(\.target, to: Tenths(raw: 60))
        model.set(\.sensitivities[.lunch], to: Tenths(raw: 20))
        model.set(\.usualMeal.start, to: 720)
        model.set(\.usualMeal.end, to: 780)
        model.set(\.usualMeal.grams, to: 60)
        #expect(model.settings.dose.usualMeal == UsualMeal(startMinute: 720, endMinute: 780, grams: 60))

        model.set(\.target, to: nil)
        model.set(\.sensitivities[.lunch], to: nil)
        model.clearUsualMeal()
        #expect(model.settings == InsulinSettings())
        #expect(fixture.settings.read() == InsulinSettings())
    }

    // MARK: Scheduled doses (11.1, 12.8, 12.9)

    @Test func dosesAreAddedOffUpToFourAndDeleted() {
        #expect(model.doses.count == 2)
        model.addDose()
        model.addDose()
        #expect(model.doses.count == 4)
        #expect(model.doses.allSatisfy { !$0.isOn })
        #expect(!model.canAddDose)
        model.addDose()
        #expect(model.doses.count == 4)

        let kept = Array(model.doses.dropFirst())
        model.deleteDose(model.doses[0].id)
        #expect(model.doses == kept)
        #expect(fixture.schedules.all() == kept)
        #expect(model.canAddDose)
    }

    @Test func aChangeIsStoredAndOneOutsideItsRangeIsNot() {
        let id = model.doses[0].id
        model.changeDose(id) { $0.units = 22 }
        model.changeDose(id) { $0.minuteOfDay = 480 }
        model.changeDose(id) { $0.kind = .bolus }
        model.changeDose(id) { $0.units = 61 }
        #expect(model.doses[0].units == 22)
        #expect(model.doses[0].minuteOfDay == 480)
        #expect(model.doses[0].kind == .bolus)
        #expect(model.doses == fixture.schedules.all())
    }

    @Test func theFirstDoseSwitchedOnAsksToNotifyAndIsOnWhateverTheAnswer() async throws {
        await model.readPermission()
        #expect(model.notifications == .undetermined)
        #expect(centre.timesAsked == 0, "opening the page asks for nothing")

        model.switchDose(model.doses[0].id, on: true)
        #expect(model.doses[0].isOn, "at once, with the question still up")
        try await answered()
        #expect(centre.timesAsked == 1)
        #expect(fixture.schedules.all()[0].isOn)

        model.switchDose(model.doses[0].id, on: false)
        model.switchDose(model.doses[1].id, on: true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(centre.timesAsked == 1)
        #expect(model.doses.map(\.isOn) == [false, true])
    }

    /// Waits for the refusal to show.
    private func answered() async throws {
        for _ in 0..<200 where model.notifications != .denied { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.notifications == .denied)
    }
}
