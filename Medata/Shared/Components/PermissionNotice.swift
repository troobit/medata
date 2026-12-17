import Platform
import SwiftUI
import Tokens
import UIKit

/// Shown where a feature that needs a permission would be (platform 3.5 to 3.7).
/// It only reports and offers the route to system settings; it never requests.
struct PermissionNotice: View {
    static let openSettingsLabel = "Open Settings"

    struct Content: Equatable {
        let text: String
        let opensSettings: Bool
    }

    let state: PermissionState
    /// Whether the feature has received any data. Where the system does not reveal a denial, this is all that is known.
    let hasData: Bool
    /// The denied state in the owner's words, as in `Camera access denied`.
    let denied: String

    @Environment(\.openURL) private var openURL

    /// Nil when nothing shows.
    var content: Content? {
        switch state {
        case .denied: Content(text: denied, opensSettings: true)
        case .undetermined where !hasData: Content(text: "No data received", opensSettings: false)
        case .undetermined, .granted: nil
        }
    }

    var body: some View {
        if let content {
            VStack(spacing: Spacing.small) {
                Text(content.text)
                    .font(.rowValue)
                    .foregroundStyle(Color.textPrimary)
                if content.opensSettings {
                    Button(Self.openSettingsLabel) {
                        // The app's own page in system settings.
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("permission.openSettings")
                }
            }
            .accessibilityIdentifier("permission.notice")
        }
    }
}
