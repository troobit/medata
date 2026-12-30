import SwiftUI
import WidgetKit

/// The widget extension: the two glucose widgets and the launcher controls.
@main
struct MedataWidgetsBundle: WidgetBundle {
    var body: some Widget {
        GlucoseWidget()
        GlucoseChartWidget()
        CaptureControl()
        LogDoseControl()
        SpeakControl()
    }
}
