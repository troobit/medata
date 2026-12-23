import Dosing
import Records
import SwiftUI
import Tokens

/// Insulin settings (dosing 10.1): the numbers the suggested dose is worked out from, the scheduled
/// doses and their reminders, in one list. Every value is changed where it stands.
struct InsulinSettingsPage: View {
    @Environment(InsulinSettingsModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            products
            ratios
            correction
            activity
            usualMeal
            scheduledDoses
            reminders
        }
        .scrollDismissesKeyboard(.immediately)
        .accessibilityIdentifier("InsulinSettingsPage")
        .noteScreen("Settings/Insulin")
        .navigationTitle("Insulin")
        // Read again on coming back from the system's settings, where it is changed (12.9).
        .task(id: scenePhase) {
            if scenePhase == .active { await model.readPermission() }
        }
    }

    // MARK: What the dose is worked out from

    private var products: some View {
        Section("Products") {
            NameRow(title: "Bolus", name: Binding(get: { model.settings.bolusProduct.rawValue }, set: { model.set(\.bolusProduct, to: $0) }))
                .accessibilityIdentifier("InsulinProduct.bolus")
            NameRow(title: "Basal", name: Binding(get: { model.settings.basalProduct.rawValue }, set: { model.set(\.basalProduct, to: $0) }))
                .accessibilityIdentifier("InsulinProduct.basal")
        }
    }

    private var ratios: some View {
        Section("Ratios") {
            ForEach(Band.allCases, id: \.self) { band in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    NumberRow(band.title, unit: "g/U", decimals: 1, maximum: Ratio.range.upperBound.raw, value: Binding(
                        get: { model.ratio(for: band).rawValue.raw },
                        // Left empty, it keeps the ratio it had: only the target and the sensitivities clear.
                        set: { if let raw = $0 { model.set(\.ratios[band], to: Tenths(raw: raw)) } }
                    ))
                    .accessibilityIdentifier("InsulinRatio.\(band.rawValue)")
                    HStack {
                        Text(band.hoursText)
                            .accessibilityIdentifier("InsulinRatioHours.\(band.rawValue)")
                        Spacer()
                        Text("= \(model.ratio(for: band).unitsPer10Grams.text) U per 10 g")
                            .accessibilityIdentifier("InsulinRatioPer10.\(band.rawValue)")
                    }
                    .font(.metadata.monospacedDigit())
                    .foregroundStyle(Color.textSecondary)
                }
            }
        }
    }

    private var correction: some View {
        Section("Correction") {
            NumberRow("Target", unit: "mmol/L", decimals: 1, maximum: CorrectionTarget.range.upperBound.raw, value: Binding(
                get: { model.settings.target?.rawValue.raw }, set: { model.set(\.target, to: $0.map(Tenths.init(raw:))) }
            ))
            .accessibilityIdentifier("InsulinTarget")
            ForEach(Band.allCases, id: \.self) { band in
                NumberRow("\(band.title) sensitivity", unit: "mmol/L per U", decimals: 1, maximum: Sensitivity.range.upperBound.raw, value: Binding(
                    get: { model.settings.sensitivities[band]?.rawValue.raw },
                    set: { model.set(\.sensitivities[band], to: $0.map(Tenths.init(raw:))) }
                ))
                .accessibilityIdentifier("InsulinSensitivity.\(band.rawValue)")
            }
        }
    }

    private var activity: some View {
        Section("Activity") {
            ForEach(ActivityKind.allCases, id: \.self) { kind in
                NumberRow("\(EventText.activityKind(kind.rawValue)) reduction", unit: "%", maximum: ActivityReduction.range.upperBound, value: Binding(
                    get: { model.settings[reduction: kind].rawValue }, set: { model.set(\.[reduction: kind], to: $0) }
                ))
                .accessibilityIdentifier("InsulinReduction.\(kind.rawValue)")
            }
            NumberRow("Lookback", unit: "h", maximum: Lookback.range.upperBound, value: Binding(
                get: { model.settings.lookback.rawValue }, set: { model.set(\.lookback, to: $0) }
            ))
            .accessibilityIdentifier("InsulinLookback")
        }
    }

    /// The meal assumed for a bolus with no food recorded, on once all three parts are set (14.1).
    private var usualMeal: some View {
        Section("Usual meal") {
            OptionalTimeRow(title: "Start", starting: 12 * 60, minute: Binding(
                get: { model.settings.usualMeal.start?.rawValue }, set: { model.set(\.usualMeal.start, to: $0) }
            ))
            .accessibilityIdentifier("InsulinMealStart")
            OptionalTimeRow(title: "End", starting: 13 * 60, minute: Binding(
                get: { model.settings.usualMeal.end?.rawValue }, set: { model.set(\.usualMeal.end, to: $0) }
            ))
            .accessibilityIdentifier("InsulinMealEnd")
            NumberRow("Carbohydrate", unit: "g", maximum: UsualMealGrams.range.upperBound, value: Binding(
                get: { model.settings.usualMeal.grams?.rawValue }, set: { model.set(\.usualMeal.grams, to: $0) }
            ))
            .accessibilityIdentifier("InsulinMealGrams")
            Button("Clear", role: .destructive, action: model.clearUsualMeal)
                .disabled(model.settings.usualMeal == InsulinSettings().usualMeal)
                .accessibilityIdentifier("InsulinMealClear")
        }
    }

    // MARK: Scheduled doses

    private var scheduledDoses: some View {
        Section("Scheduled doses") {
            // Beside the doses, which come due and show on Home without it (12.9).
            if model.notifications == .denied {
                PermissionNotice(.denied, receivedData: false, deniedLine: "Notification access denied")
            }
            ForEach(Array(model.doses.enumerated()), id: \.element.id) { index, dose in
                ScheduledDoseRow(dose: dose, index: index, model: model)
            }
            .onDelete { rows in
                rows.map { model.doses[$0].id }.forEach(model.deleteDose)
            }
            Button("Add", action: model.addDose)
                .disabled(!model.canAddDose)
                .accessibilityIdentifier("ScheduleAdd")
        }
    }

    /// Both apply to every scheduled dose (12.2).
    private var reminders: some View {
        Section("Reminders") {
            let interval = model.settings.reminderInterval.rawValue
            Stepper(value: Binding(get: { interval }, set: { model.set(\.reminderInterval, to: $0) }), in: ReminderInterval.range, step: ReminderInterval.step) {
                LabeledContent("Interval", value: "\(interval) min")
            }
            .accessibilityIdentifier("ReminderInterval")
            let repeats = model.settings.reminderRepeats.rawValue
            Stepper(value: Binding(get: { repeats }, set: { model.set(\.reminderRepeats, to: $0) }), in: RepeatCount.range) {
                LabeledContent("Repeats", value: "\(repeats)")
            }
            .accessibilityIdentifier("ReminderRepeats")
        }
    }
}

// MARK: Rows

/// A scheduled dose: its time and switch, then its units and kind (11.1).
private struct ScheduledDoseRow: View {
    let dose: ScheduledDose
    /// Its place in the list, which the UI tests find its controls by.
    let index: Int
    let model: InsulinSettingsModel

    var body: some View {
        VStack(spacing: Spacing.s) {
            HStack {
                TimePicker(title: "Time", minute: Binding(get: { dose.minuteOfDay }, set: { new in model.changeDose(dose.id) { $0.minuteOfDay = new } }))
                    .labelsHidden()
                    .accessibilityIdentifier("ScheduleTime.\(index)")
                Spacer()
                Toggle("On", isOn: Binding(get: { dose.isOn }, set: { model.switchDose(dose.id, on: $0) }))
                    .labelsHidden()
                    .accessibilityIdentifier("ScheduleOn.\(index)")
            }
            HStack(spacing: Spacing.m) {
                NumberRow("Units", unit: "U", maximum: HandEntry.units.upperBound, value: Binding(get: { dose.units }, set: { new in
                    // Left empty, it keeps the units it had.
                    if let new { model.changeDose(dose.id) { $0.units = new } }
                }))
                .accessibilityIdentifier("ScheduleUnits.\(index)")
                Picker("Kind", selection: Binding(get: { dose.kind }, set: { new in model.changeDose(dose.id) { $0.kind = new } })) {
                    ForEach(InsulinKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("ScheduleKind.\(index)")
            }
        }
    }
}

/// A setting typed on the number pad. What was typed is stored as editing ends, and the row then
/// shows what is stored: a value outside its range leaves the one it had (10.4).
private struct NumberRow: View {
    private let title: String
    private let unit: String
    private let decimals: Int
    private let maximum: Int
    /// A count of the smallest unit the row has: tenths at one decimal.
    @Binding private var value: Int?
    @State private var entry: NumberEntry

    init(_ title: String, unit: String, decimals: Int = 0, maximum: Int, value: Binding<Int?>) {
        self.title = title
        self.unit = unit
        self.decimals = decimals
        self.maximum = maximum
        _value = value
        _entry = State(initialValue: NumberEntry(decimals: decimals, maximum: maximum, prefilled: value.wrappedValue))
    }

    var body: some View {
        NumberField(title, entry: $entry, unit: unit, editingEnded: store)
            // Back to the list of settings with the number pad still up.
            .onDisappear(perform: store)
            .onChange(of: value) { entry = stored }
    }

    /// The field as it opens on the stored value.
    private var stored: NumberEntry {
        NumberEntry(decimals: decimals, maximum: maximum, prefilled: value)
    }

    private func store() {
        guard entry != stored else { return }
        value = entry.scaled
        entry = stored
    }
}

/// A product's name, stored as editing ends in the way of `NumberRow`.
private struct NameRow: View {
    let title: String
    @Binding var name: String
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: $text)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($focused)
        }
        .onAppear { text = name }
        .onChange(of: focused) {
            if !focused { store() }
        }
        .onDisappear(perform: store)
    }

    private func store() {
        if text != name { name = text }
        text = name
    }
}

/// A time of day that is not set until `Set` is tapped, which gives it `starting` to be changed from.
private struct OptionalTimeRow: View {
    let title: String
    let starting: Int
    @Binding var minute: Int?

    var body: some View {
        if let set = minute {
            TimePicker(title: title, minute: Binding(get: { set }, set: { minute = $0 }))
        } else {
            LabeledContent(title) {
                Button("Set") { minute = starting }
            }
        }
    }
}

/// A local time of day in minutes since midnight, as a compact picker.
private struct TimePicker: View {
    let title: String
    @Binding var minute: Int
    @Environment(\.calendar) private var calendar

    var body: some View {
        DatePicker(title, selection: Binding(get: { date }, set: { new in
            let parts = calendar.dateComponents([.hour, .minute], from: new)
            minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }), displayedComponents: .hourAndMinute)
    }

    /// The time on a day of its own, one on which no clock changes.
    private var date: Date {
        calendar.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: minute / 60, minute: minute % 60)) ?? .now
    }
}

private extension Band {
    /// `Breakfast`
    var title: String {
        rawValue.capitalized
    }

    /// `06:00–11:00`
    var hoursText: String {
        String(format: "%02d:00–%02d:00", hours.lowerBound, hours.upperBound)
    }
}
