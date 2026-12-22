import Estimation
import SwiftUI

/// Settings › Capture (estimation 13.1, 13.12): the capture path, the same value as the capture
/// surface's control, and `Estimate order`, the build's methods in the order in effect. Rows drag
/// with no further tap; a move writes the whole list, which applies from the next capture, and
/// `Reset` removes it, returning to the build's order.
struct CaptureSettingsPage: View {
    /// The build's order; the list shows it while the user has set none.
    let order: EstimateOrder

    @AppStorage(CaptureModel.pathKey) private var path = CapturePath.oneView
    @State private var methods: [MethodName] = []

    private let defaults = UserDefaults.standard

    var body: some View {
        List {
            Section("Capture path") {
                Picker("Capture path", selection: $path) {
                    ForEach(CapturePath.allCases, id: \.self) { Text(CaptureCopy.path($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("CapturePathSetting")
            }
            Section("Estimate order") {
                ForEach(methods, id: \.self) { method in
                    Text(method.rawValue)
                        .accessibilityIdentifier("EstimateOrder.\(method.rawValue)")
                }
                .onMove(perform: move)
                Button("Reset", action: reset)
                    .accessibilityIdentifier("EstimateOrderReset")
            }
        }
        .environment(\.editMode, .constant(.active))
        .accessibilityIdentifier("CaptureSettingsPage")
        .navigationTitle("Capture")
        .onChange(of: path, initial: true) { methods = inEffect }
    }

    /// The order a capture on the chosen path uses (4.18, 13.12).
    private var inEffect: [MethodName] {
        let user = defaults.stringArray(forKey: CaptureModel.orderKey).map { $0.map { MethodName($0) } }
        return order.methods(for: path, userOrder: user, methods: StandardVolume.carried)
    }

    /// Writes the whole list, method names only (13.12).
    private func move(from source: IndexSet, to destination: Int) {
        methods.move(fromOffsets: source, toOffset: destination)
        defaults.set(methods.map(\.rawValue), forKey: CaptureModel.orderKey)
    }

    private func reset() {
        defaults.removeObject(forKey: CaptureModel.orderKey)
        methods = inEffect
    }
}
