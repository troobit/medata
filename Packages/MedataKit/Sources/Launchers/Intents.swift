// The intents are compiled for iOS only. An `AppIntent` conformance built for macOS 27 needs macOS
// 27's AppIntents to load (`allowedExecutionTargets` is new there), so on an older Mac no package
// test bundle that links this module would load. Nothing runs these intents on macOS.
#if os(iOS)
import AppIntents
import Navigation

// Each intent runs in the app, in the foreground, and opens its destination as the matching link
// does (platform 7.2): wherever it was started (a control, Siri, Shortcuts), the one router
// `MedataApp` registers decides what is shown.
//
// The launchers provide target content, so the system hands them to the app's scene, where the root
// view opens the destination, before it calls `perform()`. The second open then changes nothing
// (platform 6.12); it is there for a run the system makes without the scene.
//
// Each is a tool, which Siri picks by its description: once an app has any tool, Siri no longer runs
// its App Shortcuts' phrases (voice 8.1).

/// The Capture launcher (platform 7.1).
@AppIntent(.tool)
public struct CaptureIntent: AppIntent, TargetContentProvidingIntent {
    public static let launcher = Launcher.capture
    public static let title: LocalizedStringResource = "Capture"
    public static let description: IntentDescription? = IntentDescription("Opens Medata's camera to photograph a meal.")
    public static let supportedModes: IntentModes = .foreground
    public static let allowedExecutionTargets: IntentExecutionTargets = .main

    @Dependency private var router: AppRouter

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        router.open(Self.launcher.destination)
        return .result()
    }
}

/// The Log dose launcher (platform 7.1).
@AppIntent(.tool)
public struct LogDoseIntent: AppIntent, TargetContentProvidingIntent {
    public static let launcher = Launcher.logDose
    public static let title: LocalizedStringResource = "Log dose"
    public static let description: IntentDescription? = IntentDescription("Opens Medata's insulin entry, to type a dose.")
    public static let supportedModes: IntentModes = .foreground
    public static let allowedExecutionTargets: IntentExecutionTargets = .main

    @Dependency private var router: AppRouter

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        router.open(Self.launcher.destination)
        return .result()
    }
}

/// The Speak launcher: the entry sheet, already listening (voice 10.3).
@AppIntent(.tool)
public struct SpeakIntent: AppIntent, TargetContentProvidingIntent {
    public static let launcher = Launcher.speak
    public static let title: LocalizedStringResource = "Speak"
    public static let description: IntentDescription? = IntentDescription("Opens Medata's entry sheet already listening, to speak a record.")
    public static let supportedModes: IntentModes = .foreground
    public static let allowedExecutionTargets: IntentExecutionTargets = .main

    @Dependency private var router: AppRouter

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        router.open(Self.launcher.destination)
        return .result()
    }
}
#endif
