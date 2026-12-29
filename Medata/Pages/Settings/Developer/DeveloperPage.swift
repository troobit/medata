import Platform
import SwiftUI

/// The Developer page (platform 4.4, 4.7, 4.8): the Developer mode switch, the size of what it has
/// collected, with the count and size of each kind, and `Delete collected data`. All but the
/// developer settings show with the switch on or off, and turning the switch off deletes nothing.
struct DeveloperPage: View {
    @Environment(DeveloperMode.self) private var developerMode
    @Environment(TrainingServices.self) private var training
    @State private var collectedBytes: Int64 = 0
    @State private var collected: [TrainingRows.Collected] = []
    @State private var confirmsDelete = false
    @AppStorage(CaptureDefaults.obliqueTiltUnlocked) private var obliqueTiltUnlocked = false
    @AppStorage(CaptureDefaults.depthSensorOff) private var depthSensorOff = false
    @AppStorage(CaptureDefaults.modelWait) private var modelWait = 30
    @AppStorage(CaptureDefaults.modelHostOn) private var modelHostOn = false
    @AppStorage(CaptureDefaults.modelHostAddress) private var modelHostAddress = ""

    /// In seconds.
    private static let modelWaits = [30, 60, 120, 300, 600]

    private let log = Log(category: "developer")

    var body: some View {
        @Bindable var developerMode = developerMode
        List {
            Toggle("Developer mode", isOn: $developerMode.isOn)
                .accessibilityIdentifier("DeveloperModeSwitch")
            Section {
                LabeledContent("Collected data", value: collectedBytes.formatted(.byteCount(style: .file)))
                    .accessibilityIdentifier("CollectedData")
                TrainingRows(collected: collected)
                Button("Delete collected data", role: .destructive) { confirmsDelete = true }
                    .accessibilityIdentifier("DeleteCollectedData")
                    .confirmationDialog("Delete collected data?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                        Button("Delete collected data", role: .destructive, action: deleteCollected)
                    }
            }
            developerSettings
        }
        .accessibilityIdentifier("DeveloperPage")
        .noteScreen("Settings/Developer")
        .navigationTitle("Developer")
        .onAppear(perform: readCollected)
    }

    /// The slot for the developer settings the training and estimation specs define (4.5). They
    /// show while developer mode is on, and what they set is read only while it is (estimation 13.9, 13.11, 13.13, 15.2).
    @ViewBuilder
    private var developerSettings: some View {
        if developerMode.isOn {
            Section {
                CaptureBundlesSwitch()
                Toggle("Oblique tilt unlocked", isOn: $obliqueTiltUnlocked)
                    .accessibilityIdentifier("ObliqueTiltUnlockedSwitch")
                Toggle("Depth sensor off", isOn: $depthSensorOff)
                    .accessibilityIdentifier("DepthSensorOffSwitch")
                Picker("Model wait", selection: $modelWait) {
                    ForEach(Self.modelWaits, id: \.self) { Text(Duration.seconds($0).formatted(.units(width: .wide))).tag($0) }
                }
                .accessibilityIdentifier("ModelWait")
            }
            Section {
                Toggle("Model host", isOn: $modelHostOn)
                    .accessibilityIdentifier("ModelHostSwitch")
                TextField("Address, as 192.168.1.5:8791", text: $modelHostAddress)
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
        readCollected()
        // So that a pull takes no copy of what was deleted (Q64).
        Task { await training.outbox.publish() }
    }

    private func readCollected() {
        collectedBytes = developerMode.collectedBytes()
        collected = training.stores.map(TrainingRows.Collected.init)
    }
}
