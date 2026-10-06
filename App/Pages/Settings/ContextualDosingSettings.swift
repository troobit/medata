import Persistence
import SwiftUI

struct ContextualDosingSettings: View {
    @Environment(HealthActivityImporter.self) private var healthActivity: HealthActivityImporter?
    @AppStorage(SettingsKeys.usualBreakfastEnabled) private var assumeBreakfast = false
    @AppStorage(SettingsKeys.usualBreakfastHour) private var breakfastHour = 8
    @AppStorage(SettingsKeys.activityDoseLookbackHours) private var activityHours = 36.0

    var body: some View {
        Section {
            DoseNumberSetting(label: "Target", key: SettingsKeys.targetGlucoseMmolL,
                              unit: "mmol/L", range: 0...35)
            DoseNumberSetting(label: "Glucose lowered by 1 U", key: SettingsKeys.sensitivityMmolLPerUnit,
                              unit: "mmol/L/U", range: 0...100)
        } header: {
            Text("Glucose correction")
        } footer: {
            Text("Uses a reading within 30 minutes of the meal. Leave blank to use meal coverage without glucose correction.")
        }
        Section {
            if let healthActivity {
                Button(healthActivity.isEnabled ? "Refresh Apple Health workouts" : "Connect Apple Health workouts") {
                    Task {
                        if healthActivity.isEnabled { await healthActivity.catchUp() }
                        else { await healthActivity.connect() }
                    }
                }
                .disabled(healthActivity.isBusy)
                if !healthActivity.status.isEmpty {
                    Text(healthActivity.status).font(.footnote).foregroundStyle(Color.textSecondary)
                }
                if healthActivity.isEnabled {
                    Button("Disconnect workouts", role: .destructive) { healthActivity.disconnect() }
                }
            }
            Stepper("Look back \(Int(activityHours)) hours", value: $activityHours, in: 1...72)
            ForEach(ActivityKind.allCases, id: \.self) { kind in
                DoseNumberSetting(label: kind.displayLabel,
                                  key: SettingsKeys.activityReductionKey(for: kind),
                                  unit: "%", range: 0...100)
            }
        } header: {
            Text("Activity meal reduction")
        } footer: {
            Text("Your chosen percentages reduce meal coverage. The greatest matching reduction applies once; glucose correction is separate. Blank means no adjustment.")
        }
        Section {
            Toggle("Assume an unrecorded breakfast", isOn: $assumeBreakfast)
            if assumeBreakfast {
                Stepper(String(format: "Usual time %02d:00", breakfastHour),
                        value: $breakfastHour, in: 0...23)
                DoseNumberSetting(label: "Usual carbohydrates", key: SettingsKeys.usualBreakfastCarbsG,
                                  unit: "g", range: 0...999)
            }
        } header: {
            Text("Usual breakfast")
        } footer: {
            Text("An assumption can explain a bolus near this time when breakfast was not recorded. It is labelled in the working and never inserts a meal or an insulin dose.")
        }
    }
}

private struct DoseNumberSetting: View {
    let label: String
    let key: String
    let unit: String
    let range: ClosedRange<Double>
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 4) {
                TextField("", text: $text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 60)
                    .focused($focused)
                    .accessibilityIdentifier(key)
                Text(unit).foregroundStyle(Color.textSecondary)
            }
        }
        .onAppear { load() }
        .onChange(of: focused) { _, active in
            if !active { commit() }
        }
        .onDisappear { commit() }
    }

    private func load() {
        let value = UserDefaults.standard.double(forKey: key)
        text = value > 0 ? String(format: "%g", value) : ""
    }

    private func commit() {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.isEmpty { UserDefaults.standard.removeObject(forKey: key) }
        else if let value = Double(input.replacingOccurrences(of: ",", with: ".")),
                value.isFinite, range.contains(value) {
            UserDefaults.standard.set(value, forKey: key)
        }
        load()
    }
}
