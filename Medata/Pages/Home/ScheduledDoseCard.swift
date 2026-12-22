import Dosing
import SwiftUI
import Tokens

/// Home's card for one outstanding occurrence of a scheduled dose (dosing 11.8): its units, kind
/// and due time, the time since the latest dose of the kind, and three controls. The log control
/// is labelled with what it writes; a throw leaves the card with `Couldn't save` (11.7).
struct ScheduledDoseCard: View {
    let card: HomeDosing.Card
    let log: () async throws -> Void
    let adjust: () -> Void
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(card.title)
                    .font(.row)
                    .accessibilityIdentifier("ScheduledDoseCard.title")
                Spacer()
                Text("due \(card.dueTime)")
                    .font(.secondaryValue.monospacedDigit())
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityIdentifier("ScheduledDoseCard.due")
            }
            if let last = card.lastLine {
                Text(last)
                    .font(.metadata)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityIdentifier("ScheduledDoseCard.last")
            }
            SaveButton(card.logLabel, write: log)
                .accessibilityIdentifier("ScheduledDoseCard.log")
            HStack(spacing: Spacing.m) {
                Button("Adjust", action: adjust)
                    .buttonStyle(.wide)
                    .accessibilityIdentifier("ScheduledDoseCard.adjust")
                Button("Scheduled doses", action: openSettings)
                    .buttonStyle(.wide)
                    .accessibilityIdentifier("ScheduledDoseCard.settings")
            }
        }
        .padding(Spacing.m)
        .background(Color.surfaceElevated, in: .rect(cornerRadius: Spacing.m))
    }
}
