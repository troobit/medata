import AppIntents
import Navigation
import SwiftUI
import Tokens
import WidgetKit
import WidgetShared

/// The four layouts of the glucose widget and what each carries beside the current glucose (11.1, 11.6).
nonisolated enum GlucoseLayout: CaseIterable, Sendable {
    case circular, rectangular, rectangularChart, small

    /// How a layout offers the refresh of 11.6.
    enum Refresh: Sendable {
        /// A button showing the refresh symbol alone.
        case button
        /// The whole widget is the button, where there is no room for one.
        case wholeWidget
        /// The layout cannot carry a button: a tap opens the Graph.
        case opensGraph
    }

    static let refreshSymbol = "arrow.clockwise"
    static let graph = URL(string: "medata://graph")

    // One constant a family, set to true only if the check on the phone shows that the family
    // cannot carry a button with an intent. The layout then opens the Graph on a tap (11.6).
    static let circularOpensGraph = false
    static let rectangularOpensGraph = false
    static let smallOpensGraph = false

    init?(family: WidgetFamily, chart: Bool) {
        switch family {
        case .accessoryCircular: self = .circular
        case .accessoryRectangular: self = chart ? .rectangularChart : .rectangular
        case WidgetFamily.systemSmall: self = .small
        default: return nil
        }
    }

    var refresh: Refresh {
        switch self {
        case .circular: Self.circularOpensGraph ? .opensGraph : .wholeWidget
        case .rectangular, .rectangularChart: Self.rectangularOpensGraph ? .opensGraph : .button
        case .small: Self.smallOpensGraph ? .opensGraph : .button
        }
    }

    /// The small layout's three buttons, each a link to its destination in the app (11.1).
    enum Launcher: CaseIterable, Sendable {
        case carbs, insulin, capture

        /// The button's whole label.
        var emoji: String {
            switch self {
            case .carbs: "🍔"
            case .insulin: "💉"
            case .capture: "📷"
            }
        }

        /// What VoiceOver reads.
        var accessibilityLabel: String {
            switch self {
            case .carbs: "Carbs"
            case .insulin: "Insulin"
            case .capture: "Capture"
            }
        }

        var destination: Destination {
            switch self {
            case .carbs: .entry(.intake)
            case .insulin: .entry(.insulin)
            case .capture: .capture
            }
        }
    }

    static let launcherHeight: CGFloat = 44

    var launchers: [Launcher] {
        self == .small ? Launcher.allCases : []
    }

    var drawsChart: Bool { self == .rectangularChart }
}

/// A glucose widget as the system shows it: the layout of its family, in the system's rendering mode.
struct GlucoseWidgetView: View {
    let entry: GlucoseEntry
    let chart: Bool

    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        if let layout = GlucoseLayout(family: family, chart: chart) {
            GlucoseWidgetContent(entry: entry, layout: layout, renderingMode: renderingMode)
                .containerBackground(for: .widget) {
                    switch layout {
                    case .circular: AccessoryWidgetBackground()
                    case .small: Color.surfaceElevated
                    case .rectangular, .rectangularChart: EmptyView()
                    }
                }
        }
    }
}

/// One layout's content. It holds no text but the value, the age, the provenance and the buttons'
/// emoji (11.7), and with no reading `—` in place of the first three (11.3).
struct GlucoseWidgetContent: View {
    let entry: GlucoseEntry
    let layout: GlucoseLayout
    let renderingMode: WidgetRenderingMode

    /// The status token where the widget is drawn in full colour; otherwise no colour is set, so
    /// the value takes the colour the system gives and nothing stands in for the status (9.4, 9.5).
    static func valueColour(_ status: GlucoseStatus?, in mode: WidgetRenderingMode) -> Color? {
        guard mode == .fullColor else { return nil }
        return switch status {
        case .low: .glucoseLow
        case .inRange: .glucoseInRange
        case .high: .glucoseHigh
        case nil: nil
        }
    }

    var body: some View {
        switch layout.refresh {
        case .wholeWidget:
            Button(intent: RefreshGlucoseIntent()) { content }
                .buttonStyle(.plain)
        case .button:
            content
        case .opensGraph:
            content.widgetURL(GlucoseLayout.graph)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch layout {
        case .circular:
            VStack(spacing: 0) {
                age.font(.caption2)
                reading(.title3.bold(), arrow: .caption.bold())
                provenance.font(.caption2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        case .rectangular:
            HStack {
                summary(.title2.bold())
                Spacer(minLength: 0)
                refreshButton
            }
        case .rectangularChart:
            HStack(spacing: Spacing.s) {
                // Stacked and no wider than its text, so the line has the rest of the width.
                summary(.title3.bold(), stacked: true)
                    .fixedSize()
                GlucoseLine(points: entry.chart, end: entry.date)
                    .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                refreshButton
            }
        case .small:
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .top) {
                    summary(.largeTitle.bold())
                    Spacer(minLength: 0)
                    refreshButton
                }
                Spacer(minLength: 0)
                HStack(spacing: Spacing.xs) {
                    ForEach(layout.launchers, id: \.self, content: launcherLink)
                }
            }
        }
    }

    /// The value with its arrow, and beneath them the provenance and the age.
    private func summary(_ font: Font, stacked: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            reading(font, arrow: .headline)
            Group {
                if stacked {
                    provenance
                    age
                } else {
                    HStack(spacing: Spacing.xs) {
                        provenance
                        age
                    }
                }
            }
            .font(.caption)
        }
    }

    private func reading(_ font: Font, arrow: Font) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            value
                .font(font.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let symbol = entry.display.trendSymbol, let name = entry.display.trendName {
                Image(systemName: symbol)
                    .font(arrow)
                    .accessibilityLabel(name)
            }
        }
    }

    @ViewBuilder
    private var value: some View {
        if let colour = Self.valueColour(entry.display.status, in: renderingMode) {
            Text(entry.display.value).foregroundStyle(colour)
        } else {
            Text(entry.display.value)
        }
    }

    @ViewBuilder
    private var provenance: some View {
        if let provenance = entry.display.provenance {
            Text(provenance)
        }
    }

    /// Counted from the time the reading was taken; the system moves the text on with no new entry (11.4).
    @ViewBuilder
    private var age: some View {
        if let time = entry.display.time {
            Text(.currentDate, format: .offset(to: time, allowedFields: [.minute, .hour, .day], maxFieldCount: 1, sign: .never))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    /// The refresh symbol alone, with no word (11.6).
    private var refreshButton: some View {
        Button(intent: RefreshGlucoseIntent()) {
            Image(systemName: GlucoseLayout.refreshSymbol)
        }
        .buttonStyle(.plain)
    }

    /// The emoji on a capsule that fills the link, so the whole capsule takes the tap.
    private func launcherLink(_ launcher: GlucoseLayout.Launcher) -> some View {
        Link(destination: launcher.destination.url) {
            Text(launcher.emoji)
                // Larger than any capsule here, so it is scaled down to what the capsule leaves it.
                .font(.system(size: GlucoseLayout.launcherHeight))
                .minimumScaleFactor(0.1)
                .lineLimit(1)
                .padding(Spacing.xs)
                .frame(maxWidth: .infinity)
                .frame(height: GlucoseLayout.launcherHeight)
                .background(Color.surfacePrimary, in: .capsule)
                .contentShape(.capsule)
        }
        .accessibilityLabel(launcher.accessibilityLabel)
    }
}

/// The `cgm` readings of the 3 hours before `end` as one line, scaled to the values it holds.
nonisolated struct GlucoseLine: Shape {
    static let span: TimeInterval = 3 * 60 * 60

    let points: [GlucosePoint]
    let end: Date

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let lowest = points.map(\.mmol).min(), let highest = points.map(\.mmol).max() else { return path }
        // A flat run of readings is drawn through the middle.
        let range = max(highest - lowest, 0.1)
        for (index, point) in points.enumerated() {
            let x = rect.minX + rect.width * (1 - end.timeIntervalSince(point.time) / Self.span)
            let y = rect.maxY - rect.height * (highest == lowest ? 0.5 : (point.mmol - lowest) / range)
            if index == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }
}
