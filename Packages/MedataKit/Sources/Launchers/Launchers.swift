// The launcher App Intents (platform 7.1, 7.2).
import AppIntents
import Navigation

/// The two launchers the user is offered. An app-icon quick action carries the raw value as its type.
public enum Launcher: String, Sendable {
    case capture, logDose

    public var destination: Destination {
        switch self {
        case .capture: .capture
        case .logDose: .entry(.insulin)
        }
    }
}

/// The intents of this module, for the app and the widgets to list.
public struct LaunchersPackage: AppIntentsPackage {}

// Every intent runs in the app's process, in the foreground, and only opens a destination on the app's
// router, as a link does. It writes nothing.

public struct CaptureIntent: AppIntent {
    public static let title: LocalizedStringResource = "Capture"
    public static let supportedModes: IntentModes = .foreground
    @available(iOS 27.0, macOS 27.0, *)
    public static var allowedExecutionTargets: IntentExecutionTargets { .main }
    static let destination = Launcher.capture.destination

    @Dependency private var router: AppRouter

    public init() {}

    @MainActor public func perform() async throws -> some IntentResult {
        router.open(Self.destination)
        return .result()
    }
}

public struct LogDoseIntent: AppIntent {
    public static let title: LocalizedStringResource = "Log dose"
    public static let supportedModes: IntentModes = .foreground
    @available(iOS 27.0, macOS 27.0, *)
    public static var allowedExecutionTargets: IntentExecutionTargets { .main }
    static let destination = Launcher.logDose.destination

    @Dependency private var router: AppRouter

    public init() {}

    @MainActor public func perform() async throws -> some IntentResult {
        router.open(Self.destination)
        return .result()
    }
}

/// Opens the preset list. Only the glucose widget's `Carbs` button uses it, so it is not offered to the user.
public struct LogCarbsIntent: AppIntent {
    public static let title: LocalizedStringResource = "Log carbs"
    public static let isDiscoverable = false
    public static let supportedModes: IntentModes = .foreground
    @available(iOS 27.0, macOS 27.0, *)
    public static var allowedExecutionTargets: IntentExecutionTargets { .main }
    static let destination = Destination.entry(.intake)

    @Dependency private var router: AppRouter

    public init() {}

    @MainActor public func perform() async throws -> some IntentResult {
        router.open(Self.destination)
        return .result()
    }
}
