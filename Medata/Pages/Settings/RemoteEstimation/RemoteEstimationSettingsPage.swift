import SwiftUI

/// Remote estimation settings. Empty until the estimation spec fills it; the name is shown so the UI tests can find the page.
struct RemoteEstimationSettingsPage: View {
    var body: some View {
        Text("Remote estimation settings")
            .accessibilityIdentifier("RemoteEstimationSettingsPage")
            .navigationTitle("Remote estimation")
    }
}
