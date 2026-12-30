import SwiftUI
import Voice

/// Settings › Voice: what a spoken dose with no kind is (voice 1.5), and how to make the shortcuts
/// that record without the app's name (10.2).
struct VoiceSettingsPage: View {
    @State private var settings = VoiceSettings.Store().read()

    var body: some View {
        List {
            Section {
                Toggle("Bolus when no kind is said", isOn: $settings.bolusWhenNoKind)
                    .accessibilityIdentifier("VoiceBolusWhenNoKind")
            } footer: {
                Text("While this is off, a spoken dose with no kind waits for you to give one. A kind you say is always the one recorded.")
            }
            Section("Shortcuts for Siri") {
                ForEach(VoiceShortcut.allCases, id: \.self) { shortcut in
                    NavigationLink(shortcut.title) { VoiceStepsPage(shortcut: shortcut) }
                        .accessibilityIdentifier("VoiceSteps.\(shortcut.rawValue)")
                }
            }
        }
        .onChange(of: settings) { VoiceSettings.Store().write(settings) }
        .accessibilityIdentifier("VoiceSettingsPage")
        .noteScreen("Settings/Voice")
        .navigationTitle("Voice")
    }
}

/// A shortcut of the user's own, made in the Shortcuts app from one of Medata's actions.
enum VoiceShortcut: String, CaseIterable {
    case dose, food, reading

    var title: String {
        switch self {
        case .dose: "Quick dose"
        case .food: "Quick food"
        case .reading: "Quick reading"
        }
    }

    /// The action's title, as `Requests.json` gives it.
    var action: String {
        switch self {
        case .dose: "Add insulin dose"
        case .food: "Record food"
        case .reading: "Record glucose"
        }
    }

    /// The value Siri asks for at each run.
    var value: String {
        switch self {
        case .dose: "Units"
        case .food: "Food"
        case .reading: "Value"
        }
    }
}

/// The steps that make one shortcut.
private struct VoiceStepsPage: View {
    let shortcut: VoiceShortcut

    var body: some View {
        List {
            Section {
                Label("In the Shortcuts app, tap **+** to make a new shortcut.", systemImage: "1.circle")
                Label("Search for **\(shortcut.action)** and add it.", systemImage: "2.circle")
                Label("Set **\(shortcut.value)** to **Ask Each Time**.", systemImage: "3.circle")
                Label("Rename the shortcut to a name of your own, such as **\(shortcut.title.lowercased())**.", systemImage: "4.circle")
                Label("Say that name to Siri, from anywhere on the phone.", systemImage: "5.circle")
            } footer: {
                if shortcut == .dose {
                    Text("Leave Kind empty and Siri asks for it, or records a bolus while “Bolus when no kind is said” is on.")
                }
            }
        }
        .accessibilityIdentifier("VoiceStepsPage")
        .noteScreen("Settings/Voice")
        .navigationTitle(shortcut.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
