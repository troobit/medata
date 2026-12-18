// Launchers: the launcher App Intents and the intent behind the widget's Carbs button. May depend on Navigation.

import Navigation

/// The two launchers (platform 7.1) and what each opens, as the matching link would (7.2). The raw
/// value is the type of the app-icon quick action in the app's Info.plist.
public enum Launcher: String, Sendable {
    case capture
    case logDose

    public var destination: Destination {
        switch self {
        case .capture: .capture
        case .logDose: .entry(.insulin)
        }
    }
}
