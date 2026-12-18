import AppIntents
import Launchers
import Testing

/// Every intent runs in the app process, in the foreground, so it reaches the router the app
/// registered and opens its destination as a link does (platform 7.2). Checked here rather than in
/// the package because `allowedExecutionTargets` exists only on iOS 27 and macOS 27.
struct LauncherIntentTests {
    @Test(arguments: [CaptureIntent.self, LogDoseIntent.self, LogCarbsIntent.self] as [any AppIntent.Type])
    func runsInTheAppInTheForeground(_ intent: any AppIntent.Type) {
        #expect(intent.allowedExecutionTargets == .main)
        #expect(intent.supportedModes == .foreground)
    }
}
