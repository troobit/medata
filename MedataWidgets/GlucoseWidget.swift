import SwiftUI
import WidgetKit

// The glucose widget in its four layouts (glucose 11.1): Lock Screen circular and rectangular and
// Home Screen small in one widget, and the Lock Screen rectangular layout with the chart in a
// second, since a widget offers each family once.

struct GlucoseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "rtob.MeData.widget.glucose", provider: GlucoseTimelineProvider(chart: false)) { entry in
            GlucoseWidgetView(entry: entry, chart: false)
        }
        .configurationDisplayName("Glucose")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, WidgetFamily.systemSmall])
    }
}

struct GlucoseChartWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "rtob.MeData.widget.glucose.chart", provider: GlucoseTimelineProvider(chart: true)) { entry in
            GlucoseWidgetView(entry: entry, chart: true)
        }
        .configurationDisplayName("Glucose chart")
        .supportedFamilies([.accessoryRectangular])
    }
}

/// Reads what only a widget has, its family and rendering mode, and draws the layout from them.
struct GlucoseWidgetView: View {
    let entry: GlucoseEntry
    let chart: Bool
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        GlucoseLayoutView(entry: entry, layout: GlucoseLayout(family: family, chart: chart), renderingMode: renderingMode)
            .buttonStyle(.plain)
            .containerBackground(.background, for: .widget)
    }
}

/// The layouts of glucose 11.1.
nonisolated enum GlucoseLayout: CaseIterable, Sendable {
    case circular, rectangular, chart, small

    init(family: WidgetFamily, chart: Bool) {
        switch family {
        case .accessoryCircular: self = .circular
        case .accessoryRectangular: self = chart ? .chart : .rectangular
        default: self = .small
        }
    }

    /// Whether the layout opens the Graph in place of carrying the refresh button (11.6).
    var opensGraph: Bool {
        switch self {
        case .circular: RefreshFallback.circular
        case .rectangular, .chart: RefreshFallback.rectangular
        case .small: RefreshFallback.small
        }
    }
}

/// One constant per family (glucose design, Widgets, Fallback). A family's is set only if the
/// phone check shows that family cannot carry a `Button(intent:)`; its layouts then use
/// `widgetURL(medata://graph)` and no button.
nonisolated enum RefreshFallback {
    static let circular = false
    static let rectangular = false
    static let small = false
}
