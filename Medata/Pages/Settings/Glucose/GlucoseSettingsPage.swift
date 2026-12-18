import SwiftUI

/// Glucose settings. Empty until the glucose spec fills it; the name is shown so the UI tests can find the page.
struct GlucoseSettingsPage: View {
    var body: some View {
        Text("Glucose settings")
            .accessibilityIdentifier("GlucoseSettingsPage")
            .navigationTitle("Glucose")
    }
}
