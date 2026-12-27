import Dosing
import Glucose
import Navigation
import Platform
import SwiftUI
import Tokens
import WidgetShared

/// Home (glucose 10): the current glucose, what dosing shows, and the four things recorded by
/// hand. Nothing else is shown: no chart, total, source state or summary (10.7).
struct HomePage: View {
    @Environment(AppRouter.self) private var router
    @Environment(GlucoseService.self) private var glucose
    @Environment(DeveloperMode.self) private var developerMode
    @Environment(HomeDosing.self) private var dosing
    @Environment(EntryPrefill.self) private var prefill
    /// Shows Insulin settings, which hold the scheduled doses.
    let showInsulinSettings: () -> Void
    /// True for a second from a press of `Log` or `Dismiss`. The next dose's card can take the place
    /// of the one pressed at once, and the second tap of a double tap is not meant for it (Q57).
    @State private var settling = false

    private static let entries: [(title: String, mode: EntryMode, identifier: String)] = [
        ("Carbs", .intake, "intake"), ("Insulin", .insulin, "insulin"),
        ("Glucose", .glucose, "glucose"), ("Activity", .activity, "activity"),
    ]

    var body: some View {
        // A card, a line and the grid can be more than a screen holds.
        ScrollView {
            VStack(spacing: Spacing.l) {
                header
                scheduledDose
                lowLine
                grid
                if developerMode.isOn {
                    developer
                }
            }
            .padding(Spacing.m)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.surfacePrimary)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("HomePage")
        .noteScreen("Home")
        .task { await dosing.observe() }
    }

    /// The current glucose, worked out again each minute so the hold window ends on time (10.2).
    /// A tap selects the Graph (10.4).
    private var header: some View {
        TimelineView(.everyMinute) { context in
            // The tick's date is the start of its minute. A reading stored since then is not
            // ahead of the clock, so the instant is the later of the tick and now.
            let display = GlucoseDisplay(glucose.current(at: max(context.date, .now)), target: glucose.settings.target)
            Button {
                router.select(.graph)
            } label: {
                GlucoseHeader(display: display)
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("HomeGlucose")
        }
    }

    /// A card for the scheduled dose that is due or next (10.5, dosing 11.8).
    @ViewBuilder
    private var scheduledDose: some View {
        if let card = dosing.card {
            ScheduledDoseCard(card: card) {
                settle()
                try await dosing.log(card.occurrence)
            } adjust: {
                prefill.open(.adjust(card.occurrence), through: router)
            } dismiss: {
                settle()
                dosing.dismiss(card.occurrence)
            } openSettings: {
                showInsulinSettings()
            }
            // A `SaveButton` stays disabled once it has written, so each occurrence has its own.
            .id(card.occurrence)
            .disabled(settling)
        }
    }

    private func settle() {
        settling = true
        Task {
            try? await Task.sleep(for: .seconds(1))
            settling = false
        }
    }

    /// A line for the latest low, if it has no carbohydrate recorded (10.5, dosing 15.2).
    @ViewBuilder
    private var lowLine: some View {
        if let low = dosing.low {
            LowLine(low: low) {
                prefill.openCarbohydrate(at: low.entryTime, through: router)
            } dismiss: {
                Task { await dosing.dismiss(low) }
            }
        }
    }

    /// The four entry modes, two by two (10.6).
    private var grid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Spacing.m), GridItem(.flexible())], spacing: Spacing.m) {
            ForEach(Self.entries, id: \.identifier) { entry in
                Button(entry.title) { router.open(.entry(entry.mode)) }
                    .buttonStyle(.wide)
                    .accessibilityIdentifier("HomeEntry.\(entry.identifier)")
            }
        }
    }

    /// What developer mode adds to Home (10.7). Empty until a spec supplies it.
    private var developer: some View {
        EmptyView()
    }
}

/// The current glucose as Home draws it (10.1): the value in its status colour with the trend
/// arrow, then the provenance and the age. With no reading it is `—` alone (10.3).
private struct GlucoseHeader: View {
    let display: GlucoseDisplay

    var body: some View {
        VStack(spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                GlucoseValueText(display)
                    .font(.largeNumber)
                if let symbol = display.trendSymbol, let name = display.trendName {
                    Image(systemName: symbol)
                        .font(.title2.bold())
                        .foregroundStyle(Color.textPrimary)
                        .accessibilityLabel(name)
                }
            }
            if let provenance = display.provenance, let time = display.time {
                HStack(spacing: Spacing.s) {
                    Text(provenance)
                    // Counted from the time the reading was taken (8.4); the text moves on by itself.
                    Text(.currentDate, format: .offset(to: time, allowedFields: [.minute, .hour, .day], maxFieldCount: 1, sign: .never))
                }
                .font(.secondaryValue)
                .foregroundStyle(Color.textSecondary)
            }
        }
    }
}
