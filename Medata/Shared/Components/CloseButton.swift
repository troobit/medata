import SwiftUI

/// The close button of a sheet or cover. Place it in `ToolbarItem(placement: .cancellationAction)`.
struct CloseButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button(role: .close) {
            dismiss()
        }
        .accessibilityIdentifier("close")
    }
}
