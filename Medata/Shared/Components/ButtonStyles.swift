import SwiftUI

/// The kit's large buttons: `Buttons/Large/Glass` and `Buttons/Large/Glass Prominent`, as wide as their container.
/// The width is given to the label, inside the system's own padding and glass, so the whole visible area
/// responds to touch (platform 9.8).
struct LargeGlassButtonStyle: PrimitiveButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        styled(
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
            }
        )
        .controlSize(.large)
    }

    @ViewBuilder
    private func styled(_ button: some View) -> some View {
        if prominent {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.glass)
        }
    }
}

extension PrimitiveButtonStyle where Self == LargeGlassButtonStyle {
    /// Neutral large button.
    static var largeGlass: Self { Self(prominent: false) }
    /// Large primary button. Neutral unless tinted; only `SaveButton` tints it.
    static var largeGlassProminent: Self { Self(prominent: true) }
}
