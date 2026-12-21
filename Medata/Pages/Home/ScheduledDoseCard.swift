import Dosing
import Records
import SwiftUI
import Tokens

/// A scheduled dose that is due (dosing 11.8): what it is and when it was due, how long ago the last
/// dose of its kind was, and its three controls. It says nothing until it is looked at.
struct ScheduledDoseCard: View {
    let card: HomeDosing.Card
    /// Writes the dose. The card goes once it is written; where the write fails it stays (11.7).
    let log: () async throws -> Void
    let adjust: () -> Void
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("\(dose) · \(EventText.time(card.occurrence.due))")
                        .font(.row.monospacedDigit())
                        .accessibilityIdentifier("ScheduledDose")
                    if let hours = card.hoursSinceLast {
                        Text("last \(card.kind.rawValue) \(hours) h ago")
                            .font(.secondaryValue.monospacedDigit())
                            .foregroundStyle(Color.textSecondary)
                            .accessibilityIdentifier("ScheduledDoseLast")
                    }
                }
                Spacer()
                Button("Insulin settings", systemImage: "gearshape", action: openSettings)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("ScheduledDoseSettings")
            }
            SaveButton("Log \(dose)", write: log)
                .accessibilityIdentifier("ScheduledDoseLog")
            Button("Adjust", action: adjust)
                .buttonStyle(.wide)
                .accessibilityIdentifier("ScheduledDoseAdjust")
        }
        .padding(Spacing.m)
        .background(Color.surfaceElevated, in: .rect(cornerRadius: Spacing.l))
    }

    /// `15 U basal`
    private var dose: String {
        "\(card.units) U \(card.kind.rawValue)"
    }
}
