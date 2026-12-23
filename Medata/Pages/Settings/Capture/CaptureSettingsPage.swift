import Estimation
import SwiftUI
import Tokens

/// `Estimate order` as Settings shows and stores it (estimation 13.12): the methods of the build's
/// method table, in the order in effect. The stored order holds method names only, under `estimateOrder`,
/// and is absent until the user rearranges the list. A capture reads it at the shutter tap.
nonisolated enum EstimateOrderSetting {
    /// The user's order with any method it lacks after it, or, with none set, the methods of the
    /// build's order for the path, with any it lacks after them.
    static func inEffect(
        stored: [String]?, build: EstimateOrder, path: CapturePath, methods: [MethodName] = StandardVolume.table.map(\.name)
    ) -> [MethodName] {
        let first = stored.map { $0.map(MethodName.init(rawValue:)) } ?? build.path(path).entries.compactMap { entry in
            if case .method(let name) = entry { name } else { nil }
        }
        let known = first.filter(methods.contains)
        return known + methods.filter { !known.contains($0) }
    }

    /// The whole list after a move, as it is stored.
    static func moved(_ methods: [MethodName], from source: IndexSet, to destination: Int) -> [String] {
        var methods = methods
        methods.move(fromOffsets: source, toOffset: destination)
        return methods.map(\.rawValue)
    }
}

/// Settings › Capture (estimation 13.1, 13.12): the capture path, the same value as the capture
/// surface's control, and `Estimate order` with `Reset`.
struct CaptureSettingsPage: View {
    @AppStorage(CaptureDefaults.path) private var path = CapturePath.oneView
    @State private var stored = UserDefaults.standard.stringArray(forKey: CaptureDefaults.estimateOrder)

    private var methods: [MethodName] {
        EstimateOrderSetting.inEffect(stored: stored, build: AppModels.estimateOrder, path: path)
    }

    var body: some View {
        List {
            Picker("Capture path", selection: $path) {
                ForEach(CapturePath.allCases, id: \.self) { Text(CaptureCopy.path($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("CapturePathSetting")
            Section("Estimate order") {
                ForEach(methods, id: \.self) { method in
                    Text(method.rawValue)
                        .accessibilityIdentifier("EstimateOrder.\(method.rawValue)")
                }
                // Moving a row writes the whole list.
                .onMove { source, destination in store(EstimateOrderSetting.moved(methods, from: source, to: destination)) }
                Button("Reset") { store(nil) }
                    .disabled(stored == nil)
                    .accessibilityIdentifier("EstimateOrderReset")
            }
        }
        // Always editing, so a row drags with no further tap.
        .environment(\.editMode, .constant(.active))
        .accessibilityIdentifier("CaptureSettingsPage")
        .noteScreen("Settings/Capture")
        .navigationTitle("Capture")
    }

    private func store(_ order: [String]?) {
        stored = order
        if let order {
            UserDefaults.standard.set(order, forKey: CaptureDefaults.estimateOrder)
        } else {
            UserDefaults.standard.removeObject(forKey: CaptureDefaults.estimateOrder)
        }
    }
}
