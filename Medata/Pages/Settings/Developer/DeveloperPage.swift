import Platform
import SwiftUI

/// The Developer page (platform 4.4, 4.7, 4.8): the Developer mode switch, the size of what it has
/// collected and `Delete collected data`. Size and delete show with the switch on or off, and turning
/// the switch off deletes nothing.
struct DeveloperPage: View {
    @Environment(DeveloperMode.self) private var developerMode
    @State private var collectedBytes: Int64 = 0
    @State private var confirmsDelete = false
    @AppStorage(CaptureModel.obliqueTiltKey) private var obliqueTiltUnlocked = false
    @AppStorage(CaptureModel.depthSensorOffKey) private var depthSensorOff = false
    @AppStorage(CaptureModel.modelHostKey) private var modelHostOn = false
    @AppStorage(CaptureModel.modelHostAddressKey) private var modelHostAddress = ""

    private let log = Log(category: "developer")

    var body: some View {
        @Bindable var developerMode = developerMode
        List {
            Toggle("Developer mode", isOn: $developerMode.isOn)
                .accessibilityIdentifier("DeveloperModeSwitch")
            Section {
                LabeledContent("Collected data", value: collectedBytes.formatted(.byteCount(style: .file)))
                    .accessibilityIdentifier("CollectedData")
                Button("Delete collected data", role: .destructive) { confirmsDelete = true }
                    .accessibilityIdentifier("DeleteCollectedData")
                    .confirmationDialog("Delete collected data?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                        Button("Delete collected data", role: .destructive, action: deleteCollected)
                    }
            }
            developerSettings
        }
        .accessibilityIdentifier("DeveloperPage")
        .navigationTitle("Developer")
        .onAppear { collectedBytes = developerMode.collectedBytes() }
    }

    /// The slot for the developer settings the training and estimation specs define (4.5). Estimation's
    /// switches and the model host's address show while developer mode is on, are off by default,
    /// and count only while it is on (estimation 13.9, 13.11, 15.2).
    @ViewBuilder
    private var developerSettings: some View {
        if developerMode.isOn {
            Section("Capture") {
                Toggle("Oblique tilt unlocked", isOn: $obliqueTiltUnlocked)
                    .accessibilityIdentifier("ObliqueTiltUnlocked")
                Toggle("Depth sensor off", isOn: $depthSensorOff)
                    .accessibilityIdentifier("DepthSensorOff")
            }
            Section("Model host") {
                Toggle("Model host", isOn: $modelHostOn)
                    .accessibilityIdentifier("ModelHost")
                TextField("Address", text: $modelHostAddress, prompt: Text(verbatim: "192.168.1.20:8791"))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("ModelHostAddress")
            }
        }
    }

    private func deleteCollected() {
        do {
            try developerMode.deleteCollected()
        } catch {
            let error = error as NSError
            log.error("delete_collected_failed", .code("\(error.domain).\(error.code)"))
        }
        // Whatever a failed collector kept is still counted here.
        collectedBytes = developerMode.collectedBytes()
    }
}
