import Estimation
import FoodLookup
import Platform
import RemoteEstimation
import SwiftUI
import Tokens

/// Settings › Food lookup (lookup 3.3, 3.5, 4.1, 4.2): the two switches, each with what it sends, how long an
/// online answer is waited for, the user's key for USDA FoodData Central, and the model that is asked. A lookup reads all of it when it starts.
struct FoodLookupSettingsPage: View {
    private let store = LookupSettings.Store()
    private let credentials = AppModels.credentials
    private let places = AppModels.places
    @State private var settings: LookupSettings
    @State private var permission: PermissionState
    @Environment(\.scenePhase) private var scenePhase

    init() {
        _settings = State(initialValue: store.read())
        _permission = State(initialValue: places.permission)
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
                PermissionNotice(permission, receivedData: true, deniedLine: "Location access denied")
            } footer: {
                Text("Sends your position to Apple Maps to find where you are.")
            }
            Section {
                Picker("Online wait", selection: $settings.wait) {
                    ForEach(LookupSettings.waits, id: \.self) { Text(Duration.seconds($0).formatted(.units(width: .wide))).tag($0) }
                }
                .accessibilityIdentifier("OnlineWait")
            }
            Section("USDA FoodData Central") {
                KeyField("Key", stored: credentials.typedKey(.foodDataCentral) ?? "") {
                    credentials.setTypedKey($0, for: .foodDataCentral, name: "fooddata_central")
                }
                .accessibilityIdentifier("FoodDataCentralKey")
            }
            Section("Remote model") {
                Text(AppModels.remote.atTap()?.settings.model.displayName ?? "No remote model set up")
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityIdentifier("LookupModel")
            }
        }
        .accessibilityIdentifier("FoodLookupPage")
        .noteScreen("Settings/FoodLookup")
        .navigationTitle("Food lookup")
        .onChange(of: settings) { store.write(settings) }
        .onChange(of: settings.useLocation) {
            // The system asks once; after that this only reads the answer (platform 3.4, 3.6).
            if settings.useLocation { Task { permission = await places.requestPermission() } }
        }
        // The user may come back from the system's settings.
        .onChange(of: scenePhase) { if scenePhase == .active { permission = places.permission } }
    }
}
