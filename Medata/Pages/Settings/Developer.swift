import Platform
import SwiftUI

/// The Developer mode switch, and the size and deletion of what developer mode has collected.
/// The size and the delete row show with the switch on or off (platform 4.4, 4.8).
struct DeveloperPage: View {
    @Environment(DeveloperMode.self) private var developerMode
    @State private var collectedBytes: Int64 = 0
    @State private var confirmingDelete = false

    var body: some View {
        @Bindable var developerMode = developerMode
        List {
            Section {
                // Turning it off deletes nothing (platform 4.7).
                Toggle("Developer mode", isOn: $developerMode.isOn)
                    .accessibilityIdentifier("developer.switch")
            }
            Section {
                LabeledContent("Collected", value: collectedBytes.formatted(.byteCount(style: .file)))
                    .accessibilityIdentifier("developer.size")
                Button("Delete collected data", role: .destructive) { confirmingDelete = true }
                    .accessibilityIdentifier("developer.delete")
                    .confirmationDialog(
                        "Delete collected data?", isPresented: $confirmingDelete, titleVisibility: .visible
                    ) {
                        Button("Delete collected data", role: .destructive) {
                            // Whatever a collector could not delete still counts in the size shown.
                            try? developerMode.deleteCollected()
                            collectedBytes = developerMode.collectedBytes()
                        }
                    }
            }
            // The developer settings of training and estimation go here, each in its own section.
        }
        .accessibilityIdentifier("page.settings.developer")
        .navigationTitle("Developer")
        .onAppear { collectedBytes = developerMode.collectedBytes() }
    }
}
