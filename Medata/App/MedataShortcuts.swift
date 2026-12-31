import AppIntents
import Launchers

/// The three launchers, offered to Spotlight, Shortcuts and the Action button (platform 7.1, voice 10.3). Siri
/// reaches them as tools, since it runs no phrase of an app that has tools (voice 8.1).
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
        AppShortcut(
            intent: SpeakIntent(),
            phrases: ["Speak to \(.applicationName)", "\(.applicationName) speak"],
            shortTitle: "Speak",
            systemImageName: "microphone"
        )
    }
}

