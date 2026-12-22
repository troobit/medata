import Dosing
import SwiftUI
import Tokens

/// Home's line for a low with no carbohydrate recorded (dosing 15.2 to 15.5): the line itself,
/// which opens the entry sheet at the low's time, and `noeat`, which dismisses it. It carries no
/// other copy and gives no sound or haptic.
struct LowLine: View {
    let low: UnansweredLow
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: Spacing.m) {
            Button(action: open) {
                Text(HomeDosing.line(for: low))
                    .font(.bodyCopy.monospacedDigit())
                    .foregroundStyle(Color.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("LowLine")
            Button("noeat", action: dismiss)
                .buttonStyle(.glass)
                .accessibilityIdentifier("LowLine.noeat")
        }
    }
}
