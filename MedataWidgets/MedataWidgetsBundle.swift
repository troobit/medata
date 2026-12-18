import SwiftUI
import WidgetKit

/// The widget extension. It holds the launcher controls; the glucose spec adds its widgets here.
@main
struct MedataWidgetsBundle: WidgetBundle {
    var body: some Widget {
        CaptureControl()
        LogDoseControl()
    }
}
