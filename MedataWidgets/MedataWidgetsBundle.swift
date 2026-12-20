import SwiftUI
import WidgetKit

/// The widget extension: the launcher controls and the glucose widgets.
@main
struct MedataWidgetsBundle: WidgetBundle {
    var body: some Widget {
        CaptureControl()
        LogDoseControl()
        GlucoseWidget()
        GlucoseChartWidget()
    }
}
