import SwiftUI
import Tokens

/// The estimating state: the loading mark, `Estimating` and the step in progress beneath it (2.5).
/// The page draws it over the frozen photos, blurred and dimmed.
struct EstimatingOverlay: View {
    static let title = "Estimating"

    let step: String

    var body: some View {
        VStack(spacing: Spacing.m) {
            EstimatingMark()
                .frame(width: Spacing.xxl * 2, height: Spacing.xxl * 2)
            Text(Self.title)
                .font(Font.row)
                .accessibilityIdentifier("CaptureEstimating")
            Text(step)
                .font(Font.metadata)
                .accessibilityIdentifier("CaptureStep")
        }
        .foregroundStyle(Color.captureChromeText)
    }
}
