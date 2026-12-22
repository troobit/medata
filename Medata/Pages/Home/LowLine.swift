import Dosing
import Records
import SwiftUI
import Tokens

/// A low with no carbohydrate recorded (dosing 15.2–15.5). A tap enters what was eaten, at the low's
/// time; `noeat` says that nothing was.
struct LowLine: View {
    let low: UnansweredLow
    let enter: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: Spacing.s) {
            Button(action: enter) {
                Text("low at \(EventText.time(low.time)) · add what you had")
                    .font(.bodyCopy.monospacedDigit())
                    .foregroundStyle(Color.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: Spacing.xxl, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("LowLine")
            Button("noeat", action: dismiss)
                .buttonStyle(.glass)
                .accessibilityIdentifier("LowNoeat")
        }
    }
}
