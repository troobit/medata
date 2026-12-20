import Platform
import SwiftUI
import UIKit

/// Shown where a feature would be when it lacks access: the feature's denied line with
/// `Open Settings` (platform 3.6), or, while access is undetermined and no data has been received,
/// `No data received`, which claims neither (3.7). It shows nothing otherwise, and never asks for
/// access itself; the module that owns the feature asks at first use (3.4).
struct PermissionNotice: View {
    static let noDataLine = "No data received"
    static let openSettingsLabel = "Open Settings"

    /// What the notice says, and whether it offers `Open Settings`.
    struct Notice: Equatable {
        let line: String
        let opensSettings: Bool
    }

    private let notice: Notice?

    @Environment(\.openURL) private var openURL

    /// `receivedData` is whether the feature has ever received data; `deniedLine` names the
    /// feature, as `Camera access denied`. `noDataLine` is for a feature that words what it has
    /// not received, as Apple Health's `No readings received` (glucose 4.4).
    init(_ state: PermissionState, receivedData: Bool, deniedLine: String, noDataLine: String = PermissionNotice.noDataLine) {
        notice = Self.notice(for: state, receivedData: receivedData, deniedLine: deniedLine, noDataLine: noDataLine)
    }

    static func notice(
        for state: PermissionState, receivedData: Bool, deniedLine: String, noDataLine: String = PermissionNotice.noDataLine
    ) -> Notice? {
        switch state {
        case .denied: Notice(line: deniedLine, opensSettings: true)
        case .undetermined where !receivedData: Notice(line: noDataLine, opensSettings: false)
        case .undetermined, .granted: nil
        }
    }

    var body: some View {
        if let notice {
            ContentUnavailableView {
                Text(notice.line)
            } actions: {
                if notice.opensSettings {
                    Button(Self.openSettingsLabel, action: openSettings)
                        .buttonStyle(.glass)
                }
            }
        }
    }

    /// Opens the app's own page in system settings.
    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }
}
