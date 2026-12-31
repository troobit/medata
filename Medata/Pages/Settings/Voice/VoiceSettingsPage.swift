import SwiftUI
import Voice

/// Settings › Voice (voice 1.5, 10.2): the `Bolus when no kind is said` switch, and the steps to make each of
/// the three shortcuts that record from anywhere.
struct VoiceSettingsPage: View {
    private let store = VoiceSettings.Store()
    @State private var settings = VoiceSettings.Store().read()

    var body: some View {
        List {
            Section {
                Toggle("Bolus when no kind is said", isOn: $settings.bolusWhenNoKind)
                    .accessibilityIdentifier("VoiceBolusWhenNoKind")
            } footer: {
                Text("While on, a spoken dose with no kind is recorded as a bolus. A kind that is said is always the one recorded.")
            }
            Section {
                ForEach(VoiceShortcut.allCases, id: \.self) { shortcut in
                    NavigationLink(shortcut.title) { VoiceStepsPage(shortcut: shortcut) }
                        .accessibilityIdentifier("VoiceSteps.\(shortcut.rawValue)")
                }
            } header: {
                Text("Shortcuts")
            } footer: {
                Text("A shortcut records from anywhere, with Medata closed. Each of these shows how to make one.")
            }
        }
        .onChange(of: settings) { store.write(settings) }
        .accessibilityIdentifier("VoiceSettingsPage")
        .noteScreen("Settings/Voice")
        .navigationTitle("Voice")
    }
}

/// A shortcut the user makes in the Shortcuts app, of one action with one value left to be asked for (voice 10.2).
nonisolated enum VoiceShortcut: String, CaseIterable {
    case dose, food, reading

    var title: String {
        switch self {
        case .dose: "Quick dose"
        case .food: "Quick food"
        case .reading: "Quick reading"
        }
    }

    /// The action to add, as the Shortcuts app names it.
    var action: String {
        switch self {
        case .dose: "Add insulin dose"
        case .food: "Record food"
        case .reading: "Record glucose"
        }
    }

    /// The value of the action to set to `Ask Each Time`.
    var value: String {
        switch self {
        case .dose: "Units"
        case .food: "Food"
        case .reading: "Value"
        }
    }

    /// What Siri then asks, as the description file words it, and an answer.
    var exchange: String {
        let (request, answer) = switch self {
        case .dose: ("dose", "4")
        case .food: ("food", "a muffin")
        case .reading: ("glucose", "6.4")
        }
        let ask = RequestCatalogue.bundled.described(request)?.values.first { $0.name == value.lowercased() }?.ask ?? ""
        return "“\(ask)”, “\(answer)”"
    }

    /// The steps, each with the name its row is found by.
    var steps: [(name: String, text: String)] {
        [
            ("open", "Open the Shortcuts app and tap + to make a new shortcut."),
            ("action", "Search the actions for Medata and add “\(action)”."),
            ("value", "In the action, tap \(value) and choose Ask Each Time."),
            ("name", "Name the shortcut with the words you will say, such as “\(title)”."),
            ("say", "Say that name to Siri. It asks for that value alone: \(exchange)."),
        ]
    }
}

/// The steps to make one shortcut, numbered in the order they are done.
struct VoiceStepsPage: View {
    let shortcut: VoiceShortcut

    var body: some View {
        List {
            Section {
                ForEach(Array(shortcut.steps.enumerated()), id: \.offset) { index, step in
                    Label {
                        Text(step.text).accessibilityIdentifier("VoiceStep.\(step.name)")
                    } icon: {
                        Image(systemName: "\(index + 1).circle")
                    }
                }
            } footer: {
                if shortcut == .dose {
                    Text("With no kind set in the action, the dose follows “Bolus when no kind is said”: a bolus while it is on, and asked for while it is off.")
                }
            }
        }
        .accessibilityIdentifier("VoiceStepsPage")
        .noteScreen("Settings/Voice/Steps")
        .navigationTitle(shortcut.title)
    }
}
