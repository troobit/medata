import AppIntents
import Launchers
import SwiftUI
import Tokens
import WidgetKit
import WidgetShared

/// One layout of glucose 11.1, drawn from an entry: the value, its age, its provenance and the
/// trend arrow when there is a trend, and the refresh control (11.6). With no reading, `—` and the
/// control (11.3). The views hold no text but the value, age, provenance and button labels (11.7).
/// The rendering mode comes in as a value, so tests draw each mode; the buttons take the style
/// set around the view.
struct GlucoseLayoutView: View {
    let entry: GlucoseEntry
    let layout: GlucoseLayout
    let renderingMode: WidgetRenderingMode
    /// The layout's own fallback unless a test sets it.
    let opensGraph: Bool

    static let graph = URL(string: "medata://graph")

    init(entry: GlucoseEntry, layout: GlucoseLayout, renderingMode: WidgetRenderingMode, opensGraph: Bool? = nil) {
        self.entry = entry
        self.layout = layout
        self.renderingMode = renderingMode
        self.opensGraph = opensGraph ?? layout.opensGraph
    }

    private var display: GlucoseDisplay { entry.display }

    var body: some View {
        content
            .widgetURL(opensGraph ? Self.graph : nil)
    }

    @ViewBuilder
    private var content: some View {
        switch layout {
        case .circular: circular
        case .rectangular: rectangular
        case .chart: chart
        case .small: small
        }
    }

    // MARK: Layouts

    /// A circle has no room for the button beside the value, so the button is the whole content.
    @ViewBuilder
    private var circular: some View {
        let readout = VStack(spacing: 0) {
            valueAndTrend
            if let time = display.time, let provenance = display.provenance {
                Group {
                    Self.age(time)
                    Text(provenance)
                }
                .font(layout.detailFont)
                .foregroundStyle(Color.textSecondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        if opensGraph {
            readout
        } else {
            Button(intent: RefreshGlucoseIntent()) { readout }
        }
    }

    private var rectangular: some View {
        HStack(alignment: .top, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: 0) {
                valueAndTrend
                ageAndProvenance
            }
            Spacer(minLength: 0)
            refreshButton.font(.headline)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                valueAndTrend
                ageAndProvenance
                Spacer(minLength: 0)
                refreshButton.font(.caption)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            if display.time != nil {
                GlucoseLine(points: entry.chart, end: entry.date)
                    .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .top, spacing: Spacing.xs) {
                VStack(alignment: .leading, spacing: 0) {
                    valueAndTrend
                    ageAndProvenance
                }
                Spacer(minLength: 0)
                refreshButton.font(.headline)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Spacer(minLength: 0)
            LaunchRow()
        }
    }

    // MARK: Parts

    private var valueAndTrend: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            GlucoseWidgetValue(display: display, renderingMode: renderingMode)
                .font(layout.valueFont)
            if let symbol = display.trendSymbol {
                Image(systemName: symbol)
                    .font(layout.trendFont)
                    .accessibilityLabel(display.trendName ?? "")
            }
        }
    }

    /// The age and the provenance, with a reading only.
    @ViewBuilder
    private var ageAndProvenance: some View {
        if let time = display.time, let provenance = display.provenance {
            HStack(spacing: Spacing.xs) {
                Self.age(time)
                Text(provenance)
            }
            .font(layout.detailFont)
            .foregroundStyle(Color.textSecondary)
        }
    }

    /// The system's self-updating relative text, so the age moves with no new entry (11.4).
    static func age(_ time: Date) -> Text {
        Text(.currentDate, format: .offset(to: time, allowedFields: [.minute, .hour, .day], maxFieldCount: 1, sign: .never))
    }

    /// The refresh symbol alone (11.6), absent where the layout opens the Graph instead.
    @ViewBuilder
    private var refreshButton: some View {
        if !opensGraph {
            Button(intent: RefreshGlucoseIntent()) {
                Image(systemName: "arrow.clockwise")
                    .accessibilityLabel("Refresh")
            }
        }
    }
}

nonisolated extension GlucoseLayout {
    var valueFont: Font {
        switch self {
        case .circular: .title3.bold().monospacedDigit()
        case .rectangular: .title2.bold().monospacedDigit()
        case .chart: .headline.monospacedDigit()
        case .small: .largeNumber
        }
    }

    var trendFont: Font {
        switch self {
        case .circular, .chart: .caption.bold()
        case .rectangular: .headline
        case .small: .title3
        }
    }

    /// The age and the provenance.
    var detailFont: Font {
        switch self {
        case .circular, .chart: .caption2
        case .rectangular, .small: .caption
        }
    }
}

/// The value in its status token where the widget is drawn in full colour; in any other mode in
/// the colour the system gives, with nothing added (glucose 9.4, 9.5, 9.6).
struct GlucoseWidgetValue: View {
    let display: GlucoseDisplay
    let renderingMode: WidgetRenderingMode

    var body: some View {
        if renderingMode == .fullColor, let status = display.status {
            Text(display.value).foregroundStyle(Self.colour(status))
        } else {
            Text(display.value)
        }
    }

    static func colour(_ status: GlucoseStatus) -> Color {
        switch status {
        case .low: .glucoseLow
        case .inRange: .glucoseInRange
        case .high: .glucoseHigh
        }
    }
}

/// The small layout's three buttons, each opening its destination in the app (11.1); a small
/// widget does not support `Link`.
struct LaunchRow: View {
    var body: some View {
        HStack(spacing: Spacing.xs) {
            launch("Carbs", LogCarbsIntent())
            launch("Insulin", LogDoseIntent())
            launch("Capture", CaptureIntent())
        }
    }

    private func launch(_ title: String, _ intent: some AppIntent) -> some View {
        Button(intent: intent) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.vertical, Spacing.xs)
                .frame(maxWidth: .infinity)
                .background(.fill.tertiary, in: Capsule())
        }
    }
}

/// The `cgm` readings of the 3 hours before `end` as one line across the width, from the lowest
/// of them at the bottom to the highest at the top (11.1). A single reading is a dot.
nonisolated struct GlucoseLine: Shape {
    let points: [GlucosePoint]
    let end: Date

    static let span: TimeInterval = 3 * 3600

    func path(in rect: CGRect) -> Path {
        guard let low = points.map(\.mmol).min(), let high = points.map(\.mmol).max() else { return Path() }
        let start = end.addingTimeInterval(-Self.span)
        let located = points.map { point in
            CGPoint(
                x: rect.minX + rect.width * point.time.timeIntervalSince(start) / Self.span,
                y: high > low ? rect.maxY - rect.height * (point.mmol - low) / (high - low) : rect.midY
            )
        }
        var path = Path()
        if located.count == 1 {
            path.addEllipse(in: CGRect(origin: located[0], size: .zero).insetBy(dx: -1, dy: -1))
        } else {
            path.addLines(located)
        }
        return path
    }
}
