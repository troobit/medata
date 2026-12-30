import FoodLookup
import Platform
import RemoteEstimation
import SwiftUI

/// Settings › Food lookup (lookup 3.3, 4.1, 4.2): the two switches, each with what it sends, the
/// user's FoodData Central key, and the model that is asked. A lookup reads all of it at the call.
struct FoodLookupSettingsPage: View {
    private let store = LookupSettings.Store()
    private let remote: RemoteEstimationStore
    @State private var settings: LookupSettings
    /// Read only while `Use my location` is on.
    @State private var location: PermissionState?
    @State private var places = PlaceFinder()
    @Environment(\.scenePhase) private var scenePhase

    init(remote: RemoteEstimationStore = AppModels.remote) {
        self.remote = remote
        _settings = State(initialValue: LookupSettings.Store().read())
    }

    var body: some View {
        Form {
            Section {
                Toggle("Online lookup", isOn: $settings.online)
                    .accessibilityIdentifier("OnlineLookupSwitch")
            } footer: {
                Text("Sends the food and the place to Open Food Facts, USDA FoodData Central and your remote model.")
            }
            Section {
                Toggle("Use my location", isOn: $settings.useLocation)
                    .disabled(!settings.online)
                    .accessibilityIdentifier("UseLocationSwitch")
                if settings.useLocation, location == .denied {
                    PermissionNotice(.denied, receivedData: false, deniedLine: "Location access denied")
                }
            } footer: {
                Text("Sends your position to Apple Maps to find where you are.")
            }
            Section("FoodData Central") {
                KeyField(title: "Key", stored: storedKey, commit: setKey)
                    .accessibilityIdentifier("FoodDataCentralKey")
            }
            Section {
                model
                    .accessibilityIdentifier("LookupModel")
            }
        }
        .accessibilityIdentifier("FoodLookupPage")
        .noteScreen("Settings/FoodLookup")
        .navigationTitle("Food lookup")
        .onChange(of: settings) { store.write(settings) }
        // Asks when the switch is turned on, and reads again on return from system settings.
        .task(id: [settings.useLocation, scenePhase == .active]) {
            guard settings.useLocation, scenePhase == .active else { return }
            location = await places.requestPermission()
        }
    }

    @ViewBuilder private var model: some View {
        if let asked = remote.atTap()?.settings.model {
            Text("Remote model: \(asked.displayName)")
        } else {
            Text("No remote model set up")
        }
    }

    private var storedKey: String {
        (try? remote.credentials.get(.foodDataCentral)).flatMap { $0 } ?? ""
    }

    /// Keeps the text as the key; no text removes it.
    private func setKey(_ text: String) {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key != storedKey else { return }
        do {
            if key.isEmpty {
                try remote.credentials.delete(.foodDataCentral)
            } else {
                try remote.credentials.set(key, for: .foodDataCentral)
            }
        } catch {
            Log(category: "settings").error("lookup_key.unsaved")
        }
    }
}
