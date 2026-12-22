import Dosing
import Foundation
import Observation
import Platform

/// The insulin settings and the scheduled doses as Insulin settings shows and changes them (dosing
/// 10.1, 11.1). Each change is stored as it is made; one outside its range changes nothing (10.4).
@Observable
final class InsulinSettingsModel {
    private(set) var settings: InsulinSettings
    private(set) var doses: [ScheduledDose]
    /// Whether the user lets the app notify; nil until it has been read.
    private(set) var notifications: PermissionState?
    private let store: InsulinSettingsStore
    private let schedules: ScheduledDoseStore
    private let reminders: ReminderScheduler

    init(store: InsulinSettingsStore = InsulinSettingsStore(), schedules: ScheduledDoseStore, reminders: ReminderScheduler) {
        self.store = store
        self.schedules = schedules
        self.reminders = reminders
        settings = store.read()
        doses = schedules.all()
    }

    // MARK: Settings

    /// The ratio in force, which is the band's default until the user sets one (2.4).
    func ratio(for band: Band) -> Ratio {
        // Every default is in the range.
        settings.ratios[band] ?? Ratio(rawValue: band.defaultRatio)!
    }

    /// Nil, for a field left empty, keeps the value the setting had.
    func set<V: RangedSetting>(_ setting: WritableKeyPath<InsulinSettings, V>, to value: V.RawValue?) {
        if let value { try? store.set(setting, to: value) }
        settings = store.read()
    }

    /// Nil clears the setting (4.3, 14.1).
    func set<V: RangedSetting>(_ setting: WritableKeyPath<InsulinSettings, V?>, to value: V.RawValue?) {
        try? store.set(setting, to: value)
        settings = store.read()
    }

    func clearUsualMeal() {
        store.clearUsualMeal()
        settings = store.read()
    }

    // MARK: Scheduled doses

    var canAddDose: Bool {
        doses.count < ScheduledDoseStore.limit
    }

    /// Adds a dose that is off, so it comes due only once its time and units are the user's.
    func addDose() {
        try? schedules.add(ScheduledDose(minuteOfDay: 12 * 60, units: 15, kind: .basal, isOn: false))
        doses = schedules.all()
    }

    /// Changes a dose from what is stored of it now.
    func changeDose(_ id: UUID, _ change: (inout ScheduledDose) -> Void) {
        guard var dose = schedules.all().first(where: { $0.id == id }) else { return }
        change(&dose)
        try? schedules.update(dose)
        doses = schedules.all()
    }

    /// Switches a dose on or off. The first to be switched on asks to notify (12.8); whatever the
    /// answer, the dose is on (12.9).
    func switchDose(_ id: UUID, on: Bool) {
        changeDose(id) { $0.isOn = on }
        if on { Task { notifications = await reminders.requestPermissionIfUndetermined() } }
    }

    func deleteDose(_ id: UUID) {
        schedules.delete(id)
        doses = schedules.all()
    }

    /// Reads whether the app may notify, and asks for nothing.
    func readPermission() async {
        notifications = await reminders.permission()
    }
}
