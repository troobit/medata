import SwiftUI

/// Capture settings. Empty until the estimation spec fills it; the name is shown so the UI tests can find the page.
struct CaptureSettingsPage: View {
    var body: some View {
        Text("Capture settings")
            .accessibilityIdentifier("CaptureSettingsPage")
            .navigationTitle("Capture")
    }
}
