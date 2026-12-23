import Records
import SwiftUI

/// The Graph's options (records 11.8): the three series switches the Graph's buttons also change,
/// the target band, and the glucose axis as automatic or with a fixed maximum.
struct GraphOptionsPage: View {
    static let sheetName = "GraphOptions"

    @Bindable var model: GraphModel

    var body: some View {
        List {
            Section {
                Toggle("Carbs", isOn: $model.options.carbs)
                    .accessibilityIdentifier("GraphOption.carbs")
                Toggle("Glucose", isOn: $model.options.glucose)
                    .accessibilityIdentifier("GraphOption.glucose")
                Toggle("Insulin", isOn: $model.options.insulin)
                    .accessibilityIdentifier("GraphOption.insulin")
            }
            Section {
                Toggle(isOn: $model.options.targetBand) {
                    Text("Target band")
                    if let target = model.target {
                        Text(EventText.targetRange(target))
                    }
                }
                .accessibilityIdentifier("GraphOption.targetBand")
            }
            Section {
                Picker("Glucose axis", selection: isFixed) {
                    Text("Auto").tag(false)
                    Text("Fixed").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("GraphOption.axis")
                if let maximum = model.options.glucoseAxisMax {
                    Stepper(value: Binding(get: { maximum }, set: { model.options.glucoseAxisMax = $0 }), in: GraphOptions.maximums) {
                        LabeledContent("Max", value: "\(maximum) mmol/L")
                    }
                    .accessibilityIdentifier("GraphOption.max")
                }
            }
        }
        .accessibilityIdentifier("GraphOptionsPage")
        .noteScreen("Graph/GraphOptions")
        .navigationTitle("Options")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                CloseButton()
                    .accessibilityIdentifier("GraphOptionsClose")
            }
        }
    }

    /// `Fixed` starts from the maximum the automatic axis shows, brought within 8 to 25.
    private var isFixed: Binding<Bool> {
        Binding(
            get: { model.options.glucoseAxisMax != nil },
            set: { model.options.glucoseAxisMax = $0 ? GraphOptions.inRange(Int(model.series.glucoseMaximum)) : nil }
        )
    }
}
