// The intents are compiled for iOS only. An `AppIntent` conformance built for macOS 27 needs macOS
// 27's AppIntents to load (`allowedExecutionTargets` is new there), so on an older Mac no package
// test bundle that links this module would load. Nothing runs these intents on macOS.
#if os(iOS)
import AppIntents
import Navigation

// Each intent runs in the app, in the foreground, and opens its destination as the matching link
// does (platform 7.2): wherever it was started (a control, Siri, Shortcuts, a widget button), the
// one router `MedataApp` registers decides what is shown.
//
// The launchers provide target content, so the system hands them to the app's scene, where the root
// view opens the destination, before it calls `perform()`. The second open then changes nothing
// (platform 6.12); it is there for a run the system makes without the scene.

/// The Capture launcher (platform 7.1).
public struct CaptureIntent: AppIntent, TargetContentProvidingIntent {
    public static let launcher = Launcher.capture
    public static let title: LocalizedStringResource = "Capture"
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
public struct LogDoseIntent: AppIntent, TargetContentProvidingIntent {
    public static let launcher = Launcher.logDose
    public static let title: LocalizedStringResource = "Log dose"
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

/// Opens the intake presets. Used only by the glucose widget's `Carbs` button (glucose 11.1), so it
/// is not a launcher and is not offered to Shortcuts or Spotlight.
public struct LogCarbsIntent: AppIntent {
    public static let title: LocalizedStringResource = "Log carbs"
    public static let isDiscoverable = false
    public static let supportedModes: IntentModes = .foreground
    public static let allowedExecutionTargets: IntentExecutionTargets = .main

    @Dependency private var router: AppRouter

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        router.open(.entry(.intake))
        return .result()
    }
}
#endif
