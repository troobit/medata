import Glucose
import Navigation
import SwiftUI
import Tokens
import WidgetShared

/// Home (glucose 10): the current glucose, topmost and largest; below it what dosing defines for
/// Home; below that the four entry buttons. Nothing else, except what developer mode adds (10.7).
struct HomePage: View {
    /// Current glucose and the target range.
    let glucose: GlucoseService

    @Environment(AppRouter.self) private var router

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xl) {
                header
                // The views dosing's design supplies for Home go here (10.5).
                grid
                // What developer mode adds to Home goes here (10.7); nothing adds to it yet.
            }
            .padding(Spacing.m)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("HomePage")
    }

    /// The current glucose, worked out again each minute so the age advances and a hold window
    /// ends on time (10.2). A tap selects the Graph (10.4).
    private var header: some View {
        TimelineView(.everyMinute) { context in
            // A tick is dated at its minute's start; a reading stored since then counts too.
            let display = Self.display(glucose, at: max(context.date, .now))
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

    /// `Carbs`, `Insulin`, `Glucose` and `Activity`, each opening the entry sheet in its mode (10.6).
    private var grid: some View {
        Grid(horizontalSpacing: Spacing.m, verticalSpacing: Spacing.m) {
            GridRow {
                entryButton("Carbs", .intake)
                entryButton("Insulin", .insulin)
            }
            GridRow {
                entryButton("Glucose", .glucose)
                entryButton("Activity", .activity)
            }
        }
    }

    private func entryButton(_ title: String, _ mode: EntryMode) -> some View {
        Button(title) { router.open(.entry(mode)) }
            .buttonStyle(.wide)
            .accessibilityIdentifier("HomeEntry.\(title)")
    }

    /// What the header draws at `instant`: current glucose by the one rule (8.1, 8.3), coloured
    /// by the target range as it stands, so a change of range recolours it (9.2).
    static func display(_ glucose: GlucoseService, at instant: Date) -> GlucoseDisplay {
        GlucoseDisplay(glucose.current(at: instant), target: glucose.settings.target)
    }
}

/// The value in its status colour and the trend arrow, with the age and the provenance below;
/// `—` alone with no reading (10.1, 10.3).
private struct GlucoseHeader: View {
    let display: GlucoseDisplay

    var body: some View {
        VStack(spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                GlucoseValueText(display.value, status: display.status)
                    .font(.largeNumber)
                if let symbol = display.trendSymbol {
                    Image(systemName: symbol)
                        .font(.title)
                        .foregroundStyle(Color.textPrimary)
                        .accessibilityLabel(display.trendName ?? "")
                }
            }
            if let time = display.time, let provenance = display.provenance {
                HStack(spacing: Spacing.s) {
                    // The system's self-updating relative text, so the age needs no new value.
                    Text(.currentDate, format: .offset(to: time, allowedFields: [.minute, .hour, .day], maxFieldCount: 1, sign: .never))
                    Text(provenance)
                }
                .font(.secondaryValue)
                .foregroundStyle(Color.textSecondary)
            }
        }
    }
}
