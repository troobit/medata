import Navigation
import Testing
import Launchers

/// Each launcher opens its destination as the matching link does (platform 7.1, 7.2). The intents
/// are iOS only; that they run in the app is checked in `MedataTests/LauncherIntentTests`.
struct LauncherTests {
    @Test func captureOpensTheCaptureSurface() {
        #expect(Launcher.capture.destination == .capture)
    }

    @Test func logDoseOpensInsulinEntry() {
        #expect(Launcher.logDose.destination == .entry(.insulin))
    }

    @Test func speakOpensTheEntrySheetListening() {
        #expect(Launcher.speak.destination == .speak)
    }
}
