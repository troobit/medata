import SwiftUI

/// The Close button of the capture cover and of the sheets (platform 9.7; `visual/components.md`,
/// Close on the capture cover and Sheet close). Place it in `ToolbarItem(placement: .cancellationAction)`;
/// it dismisses the surface it is on. The caller gives it the identifier its UI tests find it by.
struct CloseButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button(role: .close) { dismiss() }
    }
}
