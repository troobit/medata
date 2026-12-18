import SwiftUI

/// Insulin settings. Empty until the dosing spec fills it; the name is shown so the UI tests can find the page.
struct InsulinSettingsPage: View {
    var body: some View {
        Text("Insulin settings")
            .accessibilityIdentifier("InsulinSettingsPage")
            .navigationTitle("Insulin")
    }
}
