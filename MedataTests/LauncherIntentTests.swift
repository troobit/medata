import AppIntents
import Launchers
import Testing

/// Every intent runs in the app process, in the foreground, so it reaches the router the app
/// registered and opens its destination as a link does (platform 7.2). Checked here rather than in
/// the package because `allowedExecutionTargets` exists only on iOS 27 and macOS 27.
struct LauncherIntentTests {
    @Test(arguments: [CaptureIntent.self, LogDoseIntent.self, SpeakIntent.self] as [any AppIntent.Type])
    func runsInTheAppInTheForeground(_ intent: any AppIntent.Type) {
        #expect(intent.allowedExecutionTargets == .main)
        #expect(intent.supportedModes == .foreground)
    }

    /// The system hands only such an intent to the app's scene before it runs it.
    @Test(arguments: [CaptureIntent.self, LogDoseIntent.self, SpeakIntent.self] as [any AppIntent.Type])
    func aLauncherIsHandedToTheScene(_ intent: any AppIntent.Type) {
        #expect(intent is any TargetContentProvidingIntent.Type)
    }

    /// Siri runs no App Shortcut's phrase of an app that has tools, so each launcher is a tool with a description (voice 8.1).
    @Test(arguments: [CaptureIntent.self, LogDoseIntent.self, SpeakIntent.self] as [any AppIntent.Type])
    func aLauncherIsAToolWithADescription(_ intent: any AppIntent.Type) {
        #expect(intent is any ToolIntent.Type)
        #expect(intent.description != nil)
    }

    /// What the scene's handler and `perform()` both open.
    @Test func eachLauncherOpensItsDestination() {
        #expect(CaptureIntent.launcher.destination == .capture)
        #expect(LogDoseIntent.launcher.destination == .entry(.insulin))
        #expect(SpeakIntent.launcher.destination == .speak)
    }
}
