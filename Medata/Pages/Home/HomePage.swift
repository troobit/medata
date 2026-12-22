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
    @Environment(HomeDosing.self) private var homeDosing
    @Environment(EntryPrefill.self) private var prefill
    @Environment(SettingsNavigation.self) private var settings

    private static let entries: [(title: String, mode: EntryMode, identifier: String)] = [
        ("Carbs", .intake, "intake"), ("Insulin", .insulin, "insulin"),
        ("Glucose", .glucose, "glucose"), ("Activity", .activity, "activity"),
    ]

    var body: some View {
        // With four cards and a line or two the page is taller than the screen.
        ScrollView {
            VStack(spacing: Spacing.l) {
                header
                dosing
                grid
                if developerMode.isOn {
                    developer
                }
            }
            .padding(Spacing.m)
            .frame(maxWidth: .infinity, alignment: .top)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("HomePage")
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.surfacePrimary)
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

    /// What dosing supplies for Home (10.5): one card for each outstanding scheduled dose,
    /// earliest due first, then one line for each unanswered low, latest first (dosing 11.8, 15.2).
    @ViewBuilder
    private var dosing: some View {
        ForEach(homeDosing.cards) { card in
            ScheduledDoseCard(card: card) {
                try await homeDosing.log(card.occurrence)
            } adjust: {
                prefill.insulin = .adjust(card.occurrence)
                router.open(.entry(.insulin))
            } openSettings: {
                settings.path = [.insulin]
                router.select(.settings)
            }
        }
        ForEach(homeDosing.lows) { low in
            LowLine(low: low) {
                prefill.time = low.entryTime
                router.open(.entry(.intake))
            } dismiss: {
                Task { try? await homeDosing.dismiss(low) }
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
