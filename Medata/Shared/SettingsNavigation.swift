import Observation

/// Which page Settings shows beneath its top level. A control elsewhere sets it and selects the
/// Settings tab, as the scheduled-dose card does for Insulin settings (dosing 11.8).
@Observable
final class SettingsNavigation {
    var path: [SettingsPage.Row] = []
}
