import AppIntents
import Launchers

/// The two launchers, offered to Siri, Spotlight and Shortcuts (platform 7.1).
struct MedataShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CaptureIntent(),
            phrases: ["Capture with \(.applicationName)", "\(.applicationName) capture"],
            shortTitle: "Capture",
            systemImageName: "camera"
        )
        AppShortcut(
            intent: LogDoseIntent(),
            phrases: ["Log a dose in \(.applicationName)", "\(.applicationName) log dose"],
            shortTitle: "Log dose",
            systemImageName: "syringe"
        )
    }
}

