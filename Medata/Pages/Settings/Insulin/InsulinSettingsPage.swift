import Dosing
import Records
import SwiftUI
import Tokens

/// Insulin settings (dosing 10.1): one list, every value edited in place. In order: the product
/// names, the four ratios, the correction target and the four sensitivities, the reduction for
/// each activity kind and the lookback, the usual meal, the scheduled doses, and the reminder
/// interval and repeat count.
struct InsulinSettingsPage: View {
    @Environment(InsulinSettingsModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    private static let bands: [(band: Band, title: String)] = [
        (.overnight, "Overnight 00:00–06:00"), (.breakfast, "Breakfast 06:00–11:00"),
        (.lunch, "Lunch 11:00–16:00"), (.dinner, "Dinner 16:00–24:00"),
    ]

    var body: some View {
        Form {
            products
            ratios
            correction
            activity
            usualMeal
            ScheduledDosesSection(model: model)
            reminders
        }
        .scrollDismissesKeyboard(.immediately)
        .accessibilityIdentifier("InsulinSettingsPage")
        .navigationTitle("Insulin")
        // Also when the app comes back from system settings, where access is changed.
        .task(id: scenePhase) { await model.refresh() }
    }

    private var products: some View {
        Section("Product names") {
            SettingField("Bolus", value: model.settings.bolusProduct.raw, identifier: "bolusProduct", keyboard: .default) {
                model.setProduct(.bolus, $0)
            }
            SettingField("Basal", value: model.settings.basalProduct.raw, identifier: "basalProduct", keyboard: .default) {
                model.setProduct(.basal, $0)
            }
        }
    }

    /// Each ratio with the same ratio as units per 10 g beneath it (10.3). A band the user has
    /// not set shows the ratio the calculation uses for it (2.4).
    private var ratios: some View {
        Section("Carbohydrate ratios") {
            ForEach(Self.bands, id: \.band) { item in
                let ratio = model.settings.ratios[item.band]?.raw ?? Band.defaultRatio[item.band] ?? Tenths(raw: 100)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    SettingField(item.title, value: ratio.description, unit: "g/U", identifier: "ratio.\(item.band.rawValue)") {
                        model.setRatio(item.band, $0)
                    }
                    Text(InsulinSettingsModel.perTenGrams(ratio))
                        .font(.metadata)
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityIdentifier("InsulinSetting.ratioPer10.\(item.band.rawValue)")
                }
            }
        }
    }

    private var correction: some View {
        Section("Correction") {
            SettingField("Target", value: model.settings.target?.raw.description ?? "", unit: "mmol/L", identifier: "target") {
                model.setTarget($0)
            }
            ForEach(Self.bands, id: \.band) { item in
                SettingField(
                    item.title, value: model.settings.sensitivities[item.band]?.raw.description ?? "", unit: "mmol/L per U",
                    identifier: "sensitivity.\(item.band.rawValue)"
                ) {
                    model.setSensitivity(item.band, $0)
                }
            }
        }
    }

    private var activity: some View {
        Section("Activity reduction") {
            ForEach(ActivityKind.allCases, id: \.self) { kind in
                SettingField(
                    EventText.activityKind(kind.rawValue), value: String(model.settings[reduction: kind].raw), unit: "%",
                    identifier: "reduction.\(kind.rawValue)", keyboard: .numberPad
                ) {
                    model.setReduction(kind, $0)
                }
            }
            Stepper(value: Binding(get: { model.settings.lookback.raw }, set: model.setLookback), in: 1...72) {
                LabeledContent("Lookback", value: "\(model.settings.lookback.raw) h")
            }
            .accessibilityIdentifier("InsulinSetting.lookback")
        }
    }

    /// On only with all three set (14.1).
    private var usualMeal: some View {
        Section("Usual meal") {
            SettingField(
                "From", value: model.settings.usualMealStart.map { InsulinSettingsModel.timeText($0.raw) } ?? "",
                identifier: "usualStart", keyboard: .numbersAndPunctuation
            ) {
                model.setUsualMealStart($0)
            }
            SettingField(
                "To", value: model.settings.usualMealEnd.map { InsulinSettingsModel.timeText($0.raw) } ?? "",
                identifier: "usualEnd", keyboard: .numbersAndPunctuation
            ) {
                model.setUsualMealEnd($0)
            }
            SettingField(
                "Carbohydrate", value: model.settings.usualMealGrams.map { String($0.raw) } ?? "", unit: "g",
                identifier: "usualGrams", keyboard: .numberPad
            ) {
                model.setUsualMealGrams($0)
            }
            Button("Clear", action: model.clearUsualMeal)
                .accessibilityIdentifier("InsulinSetting.usualClear")
        }
    }

    private var reminders: some View {
        Section("Reminders") {
            Stepper(value: Binding(get: { model.settings.reminderInterval.raw }, set: model.setReminderInterval), in: 5...240, step: 5) {
                LabeledContent("Interval", value: "\(model.settings.reminderInterval.raw) min")
            }
            .accessibilityIdentifier("InsulinSetting.interval")
            Stepper(value: Binding(get: { model.settings.repeats.raw }, set: model.setRepeats), in: 0...12) {
                LabeledContent("Repeats", value: "\(model.settings.repeats.raw)")
            }
            .accessibilityIdentifier("InsulinSetting.repeats")
        }
    }
}

/// The scheduled doses, each edited in place, and `Add`, which is disabled at four (11.1). The
/// denied notice shows here while notification access is denied; a dose can still be switched
/// on and still comes due on Home (12.9).
private struct ScheduledDosesSection: View {
    let model: InsulinSettingsModel

    var body: some View {
        Section("Scheduled doses") {
            PermissionNotice(model.permission, receivedData: true, deniedLine: "Notification access denied")
            ForEach(Array(model.schedules.enumerated()), id: \.element.id) { index, dose in
                rows(for: dose, identifier: "Schedule.\(index)")
            }
            Button("Add", action: model.addSchedule)
                .disabled(!model.canAddSchedule)
                .accessibilityIdentifier("ScheduleAdd")
        }
    }

    @ViewBuilder
    private func rows(for dose: ScheduledDose, identifier: String) -> some View {
        Toggle("\(dose.timeText) · \(dose.units) U \(dose.kind.rawValue)", isOn: binding(dose, \.isOn))
            .accessibilityIdentifier("\(identifier).on")
        DatePicker("Time", selection: time(of: dose), displayedComponents: .hourAndMinute)
            .accessibilityIdentifier("\(identifier).time")
        Stepper(value: binding(dose, \.units), in: HandEntry.units) {
            LabeledContent("Units", value: "\(dose.units) U")
        }
        .accessibilityIdentifier("\(identifier).units")
        Picker("Kind", selection: binding(dose, \.kind)) {
            Text("Bolus").tag(InsulinKind.bolus)
            Text("Basal").tag(InsulinKind.basal)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("\(identifier).kind")
        Button("Delete", role: .destructive) { model.deleteSchedule(dose.id) }
            .accessibilityIdentifier("\(identifier).delete")
    }

    private func binding<Value>(_ dose: ScheduledDose, _ keyPath: WritableKeyPath<ScheduledDose, Value>) -> Binding<Value> {
        Binding(get: { dose[keyPath: keyPath] }, set: { value in
            var changed = dose
            changed[keyPath: keyPath] = value
            model.update(changed)
        })
    }

    /// The time of day as a date on the device's calendar, which is what the picker edits.
    private func time(of dose: ScheduledDose) -> Binding<Date> {
        let calendar = Calendar.current
        return Binding(get: {
            calendar.date(bySettingHour: dose.minuteOfDay / 60, minute: dose.minuteOfDay % 60, second: 0, of: calendar.startOfDay(for: .now)) ?? .now
        }, set: { date in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            var changed = dose
            changed.minuteOfDay = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            model.update(changed)
        })
    }
}

/// One value typed in place. The text is handed to `commit` when the field loses focus or the
/// page closes; the row then shows `value`, which is the stored one, so text the store refused
/// is gone and the value it had is back (10.4).
private struct SettingField: View {
    private let title: String
    private let value: String
    private let unit: String?
    private let identifier: String
    private let keyboard: UIKeyboardType
    private let commit: (String) -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    init(
        _ title: String, value: String, unit: String? = nil, identifier: String, keyboard: UIKeyboardType = .decimalPad,
        commit: @escaping (String) -> Void
    ) {
        self.title = title
        self.value = value
        self.unit = unit
        self.identifier = identifier
        self.keyboard = keyboard
        self.commit = commit
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: Spacing.xs) {
                TextField(title, text: $text, prompt: Text("–"))
                    .multilineTextAlignment(.trailing)
                    .keyboardType(keyboard)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .onSubmit { focused = false }
                    .accessibilityIdentifier("InsulinSetting.\(identifier)")
                if let unit {
                    Text(unit)
                        .foregroundStyle(Color.textSecondary)
                }
            }
        }
        // Also while focused: the stored value changes then only from elsewhere, as `Clear` does,
        // and text left in the field would be stored again when the focus leaves.
        .onChange(of: value, initial: true) {
            text = value
        }
        .onChange(of: focused) {
            guard !focused else { return }
            commit(text)
            // The stored value as it was; a value that was kept follows by `onChange(of: value)`.
            text = value
        }
        .onDisappear {
            if focused { commit(text) }
        }
    }
}
