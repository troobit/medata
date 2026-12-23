import Dosing
import Navigation
import SwiftUI
import Tokens

/// The working of a suggested dose (dosing section 7), in a sheet over the page whose pill was
/// tapped. It draws `WorkingLines` for the dose the pill shows, and has no other text (7.9).
struct DoseWorkingPage: View {
    static let sheetName = "doseWorking"

    let working: DoseWorking
    /// An estimated meal's, from the page that shows it (7.7).
    var tier: ConfidenceTier?
    var markers: [String] = []

    @Environment(AppRouter.self) private var router
    @Environment(EntryPrefill.self) private var prefill
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let lines = WorkingLines.make(working, zone: .current, tier: tier?.rawValue, markers: markers)
        NavigationStack {
            List(Array(lines.enumerated()), id: \.offset) { _, line in
                row(line)
            }
            .accessibilityIdentifier("DoseWorkingPage")
            .noteScreen("DoseWorking")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton()
                        .accessibilityIdentifier("DoseWorkingClose")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func row(_ line: WorkingLine) -> some View {
        if case .unbolused(let meal) = line.kind {
            Button { recordBolus(for: meal) } label: {
                HStack {
                    WorkingLineRow(line: line)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .accessibilityIdentifier("WorkingLine.unbolused")
        } else {
            WorkingLineRow(line: line)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("WorkingLine.\(line.kind)")
        }
    }

    /// Opens the insulin sheet at that meal's time (7.12). This sheet closes first. A form under it
    /// that holds a typed amount is kept, and the insulin sheet opens when it closes (platform 6.10).
    private func recordBolus(for meal: DoseWorking.Unbolused) {
        prefill.open(.unbolused(subject: meal.id, time: meal.time.instant), through: router)
        dismiss()
    }
}

/// One line: what it is and what it adds to the result, with what that was worked out from beneath.
private struct WorkingLineRow: View {
    let line: WorkingLine

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(line.text)
                    .font(line.kind == .result ? .row.monospacedDigit() : .bodyCopy)
                    .foregroundStyle(Color.textPrimary)
                Spacer()
                if let units = line.units {
                    Text(units)
                        .font(.row.monospacedDigit())
                        .foregroundStyle(Color.textPrimary)
                }
            }
            ForEach(Array(line.details.enumerated()), id: \.offset) { _, detail in
                Text(detail)
                    .font(.metadata.monospacedDigit())
                    .foregroundStyle(Color.textSecondary)
            }
        }
    }
}
