import Estimation
import SwiftUI
import Tokens

/// One signal of the review and meal detail, as its own row: a symbol with text (estimation 7.5;
/// copy from `visual/pages/meal-review.md`, Signals).
struct SignalRow: View {
    let signal: Signal

    var body: some View {
        Label(Self.copy(signal), systemImage: Self.symbol(signal))
            .font(.secondaryValue)
            .foregroundStyle(Color.textSecondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.copy(signal))
            .accessibilityIdentifier("Signal.\(signal.rawValue)")
    }

    static func copy(_ signal: Signal) -> String {
        switch signal {
        case .uncalibrated: "Uncalibrated estimate"
        case .calibrationUnverified: "Calibration unverified"
        case .liquidOverEstimate: "Liquid · may be over-estimated"
        case .liquidNotEstimated: "Liquid · not estimated"
        case .unknownRegion: "Unknown region · not in total"
        case .madeWithoutMeasurements: "Made without measurements"
        }
    }

    private static func symbol(_ signal: Signal) -> String {
        switch signal {
        case .uncalibrated, .calibrationUnverified: "scalemass"
        case .liquidOverEstimate, .liquidNotEstimated: "drop"
        case .unknownRegion: "questionmark.square.dashed"
        case .madeWithoutMeasurements: "ruler"
        }
    }
}
