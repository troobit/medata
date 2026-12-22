import Dosing
import Foundation
import Observation
import Platform
import Records

/// Insulin settings, apart from its view (dosing section 10, 11.1, 12.8, 12.9). Every edit goes
/// to `InsulinSettingsStore.set` or `ScheduledDoseStore`; a value the store refuses changes
/// nothing, so the row shows the value it had (10.4).
@Observable
final class InsulinSettingsModel {
    private(set) var settings: InsulinSettings
    private(set) var schedules: [ScheduledDose]
    /// Notification access, for the notice beside the scheduled doses (12.9).
    private(set) var permission = PermissionState.undetermined

    private let store: InsulinSettingsStore
    private let scheduleStore: ScheduledDoseStore
    private let reminders: ReminderScheduler

    init(settings: InsulinSettingsStore, schedules: ScheduledDoseStore, reminders: ReminderScheduler) {
        store = settings
        scheduleStore = schedules
        self.reminders = reminders
        self.settings = settings.read()
        self.schedules = schedules.all()
    }

    /// Reads what is stored and the notification access, as the page appears and as the app
    /// comes back from system settings. It asks for nothing (12.8).
    func refresh() async {
        settings = store.read()
        schedules = scheduleStore.all()
        permission = await reminders.permission()
    }

    var canAddSchedule: Bool { schedules.count < ScheduledDoseStore.limit }

    // MARK: Values typed as text

    func setProduct(_ kind: InsulinKind, _ text: String) {
        set(kind == .bolus ? \.bolusProduct : \.basalProduct, to: text.trimmingCharacters(in: .whitespaces))
    }

    func setRatio(_ band: Band, _ text: String) {
        guard let value = Self.tenths(text) else { return }
        change { try store.set(\.ratios[band], to: value) }
    }

    /// Empty text clears the target (4.3).
    func setTarget(_ text: String) {
        guard let value = Self.optional(text, Self.tenths) else { return }
        change { try store.set(\.target, to: value) }
    }

    /// Empty text clears the band's sensitivity (4.3).
    func setSensitivity(_ band: Band, _ text: String) {
        guard let value = Self.optional(text, Self.tenths) else { return }
        change { try store.set(\.sensitivities[band], to: value) }
    }

    func setReduction(_ kind: ActivityKind, _ text: String) {
        guard let value = Int(text) else { return }
        set(\.[reduction: kind], to: value)
    }

    /// Empty text clears that part of the usual meal, which is then off (14.1).
    func setUsualMealStart(_ text: String) {
        guard let value = Self.optional(text, Self.minuteOfDay) else { return }
        change { try store.set(\.usualMealStart, to: value) }
    }

    func setUsualMealEnd(_ text: String) {
        guard let value = Self.optional(text, Self.minuteOfDay) else { return }
        change { try store.set(\.usualMealEnd, to: value) }
    }

    func setUsualMealGrams(_ text: String) {
        guard let value = Self.optional(text, { Int($0) }) else { return }
        change { try store.set(\.usualMealGrams, to: value) }
    }

    func clearUsualMeal() {
        change {
            try store.set(\.usualMealStart, to: nil)
            try store.set(\.usualMealEnd, to: nil)
            try store.set(\.usualMealGrams, to: nil)
        }
    }

    // MARK: Values stepped

    func setLookback(_ hours: Int) { set(\.lookback, to: hours) }
    func setReminderInterval(_ minutes: Int) { set(\.reminderInterval, to: minutes) }
    func setRepeats(_ count: Int) { set(\.repeats, to: count) }

    // MARK: Scheduled doses (11.1)

    /// A new dose starts as 15 U basal at 12:00, switched off, for the user to change.
    func addSchedule() {
        changeSchedules { try scheduleStore.add(ScheduledDose(minuteOfDay: 12 * 60, units: 15, kind: .basal)) }
    }

    /// Stores a dose's time, units, kind and switch. Switching one on asks for notification
    /// access while it has not been asked for (12.8); the dose is on whatever the answer (12.9).
    func update(_ dose: ScheduledDose) {
        let switchedOn = dose.isOn && schedules.first { $0.id == dose.id }?.isOn == false
        changeSchedules { try scheduleStore.update(dose) }
        guard switchedOn else { return }
        Task { permission = await reminders.requestPermissionIfUndetermined() }
    }

    func deleteSchedule(_ id: UUID) {
        changeSchedules { try scheduleStore.delete(id) }
    }

    // MARK: Text

    /// `5`, `5.0` and `5,0` are 50 tenths; a second decimal place is not a value.
    static func tenths(_ text: String) -> Tenths? {
        let parts = text.replacing(",", with: ".").split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts[0].allSatisfy(\.isNumber), let whole = Int(parts[0]) else { return nil }
        guard parts.count == 2, !parts[1].isEmpty else { return Tenths(raw: whole * 10) }
        guard parts[1].count == 1, let tenth = Int(parts[1]) else { return nil }
        return Tenths(raw: whole * 10 + tenth)
    }

    /// `7:30`, `07:30` and `0730` are minute 450 of the day.
    static func minuteOfDay(_ text: String) -> Int? {
        let digits = text.filter(\.isNumber)
        let separators = text.filter { !$0.isNumber }
        guard (3...4).contains(digits.count), separators.isEmpty || separators == ":" || separators == ".",
              let hour = Int(digits.dropLast(2)), let minute = Int(digits.suffix(2)), hour < 24, minute < 60 else { return nil }
        return hour * 60 + minute
    }

    static func timeText(_ minuteOfDay: Int) -> String {
        String(format: "%02d:%02d", minuteOfDay / 60, minuteOfDay % 60)
    }

    /// `= 2.0 U per 10 g` for 5.0 g/U (10.3).
    static func perTenGrams(_ ratio: Tenths) -> String {
        "= \(Tenths(raw: roundedQuotient(1000, ratio.raw))) U per 10 g"
    }

    // MARK: Private

    /// Empty text is a cleared value (`.some(nil)`); text that is no value is nil, and nothing is set.
    private static func optional<Value>(_ text: String, _ parse: (String) -> Value?) -> Value?? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return .some(nil) }
        return parse(text).map { .some($0) }
    }

    private func set<V: RangedSetting>(_ keyPath: WritableKeyPath<InsulinSettings, V>, to value: V.Raw) {
        change { try store.set(keyPath, to: value) }
    }

    /// A refused value throws before any write (10.4); either way the page shows what is stored.
    private func change(_ write: () throws -> Void) {
        try? write()
        settings = store.read()
    }

    private func changeSchedules(_ write: () throws -> Void) {
        try? write()
        schedules = scheduleStore.all()
    }
}
