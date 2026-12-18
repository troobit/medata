import SwiftUI

/// The shared button styles (platform 9.7, 9.8): a large glass button as wide as the space it is
/// given. The width and the hit shape are set on the label, inside the button, and the system glass
/// style draws its padding and background around the label, so the whole visible button responds
/// to touch. A page never pads, sizes or fills a button from outside its label.
struct WideButtonStyle: PrimitiveButtonStyle {
    let prominent: Bool

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        let button = Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
        }
        .controlSize(.large)

        if prominent {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.glass)
        }
    }
}

extension PrimitiveButtonStyle where Self == WideButtonStyle {
    /// Neutral glass (`Buttons/Large/Glass`).
    static var wide: Self { WideButtonStyle(prominent: false) }
    /// Prominent glass (`Buttons/Large/Glass Prominent`), coloured by `.tint`.
    static var wideProminent: Self { WideButtonStyle(prominent: true) }
}
