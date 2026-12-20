import AppIntents
import SwiftUI
import Tokens
import WidgetKit

/// The glucose widget on the Lock Screen (circular, rectangular) and the Home Screen and StandBy
/// (small) (glucose 11.1).
struct GlucoseWidget: Widget {
    static let kind = "rtob.MeData.widget.glucose"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: GlucoseTimelineProvider(chart: false)) { entry in
            GlucoseWidgetView(entry: entry, chart: false)
        }
        .configurationDisplayName("Glucose")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, WidgetFamily.systemSmall])
    }
}

/// The Lock Screen rectangular layout with the last 3 hours of `cgm` readings as a line (11.1).
struct GlucoseChartWidget: Widget {
    static let kind = "rtob.MeData.widget.glucose.chart"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: GlucoseTimelineProvider(chart: true)) { entry in
            GlucoseWidgetView(entry: entry, chart: true)
        }
        .configurationDisplayName("Glucose chart")
        .supportedFamilies([.accessoryRectangular])
    }
}

/// The refresh control's action (11.6). It runs in the extension and does nothing itself: after
/// a widget's button intent returns, the system builds the widget's timeline again, which reads
/// the snapshot the app wrote at its last store. The app is not opened.
nonisolated struct RefreshGlucoseIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh glucose"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        .result()
    }
}
