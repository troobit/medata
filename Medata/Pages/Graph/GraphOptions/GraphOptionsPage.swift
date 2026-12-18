import Records
import SwiftUI

/// The Graph's options: the same series switches as its buttons, the target band, and the glucose
/// axis as automatic or with a fixed maximum from 8 to 25 mmol/L, all kept between launches (records
/// 11.7, 11.8).
struct GraphOptionsPage: View {
    @Bindable var model: GraphModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Carbs", isOn: $model.showsCarbs)
                    Toggle("Glucose", isOn: $model.showsGlucose)
                    Toggle("Insulin", isOn: $model.showsInsulin)
                }
                Section {
                    Toggle(isOn: $model.showsTarget) {
                        Text("Target band")
                        if let target = model.target {
                            Text(EventText.glucoseRange(target))
                        }
                    }
                }
                Section("Glucose axis") {
                    Picker("Glucose axis", selection: Binding { model.axisMaximum != nil } set: { model.setFixedAxis($0) }) {
                        Text("Auto").tag(false)
                        Text("Fixed").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityIdentifier("GraphAxis")
                    if let maximum = model.axisMaximum {
                        Stepper(
                            "Max \(maximum) mmol/L", value: Binding { maximum } set: { model.setAxisMaximum($0) },
                            in: GraphModel.axisMaximums
                        )
                        .accessibilityIdentifier("GraphAxisMax")
                    }
                }
            }
            .accessibilityIdentifier("GraphOptionsPage")
            .navigationTitle("Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton()
                        .accessibilityIdentifier("GraphOptionsClose")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
