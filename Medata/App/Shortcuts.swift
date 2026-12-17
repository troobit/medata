import AppIntents
import MedataKit

/// The app's intents are those of the `Launchers` module.
struct MedataIntents: AppIntentsPackage {
    nonisolated static var includedPackages: [any AppIntentsPackage.Type] { [LaunchersPackage.self] }
}

/// Offers the two launchers to Siri, Spotlight and Shortcuts (platform 7.1).
struct MedataShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CaptureIntent(),
            phrases: ["Capture in \(.applicationName)", "Capture a meal in \(.applicationName)"],
            shortTitle: "Capture", systemImageName: "camera")
        AppShortcut(
            intent: LogDoseIntent(),
            phrases: ["Log dose in \(.applicationName)", "Log a dose in \(.applicationName)"],
            shortTitle: "Log dose", systemImageName: "syringe")
    }
}
