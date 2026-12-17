import AppIntents
import Launchers
import SwiftUI
import WidgetKit

/// The controls for Control Centre and the Lock Screen. The glucose spec adds its widgets here.
/// `Launchers` is linked statically, so its intents are already in this extension's metadata
/// and no `AppIntentsPackage` lists it.
@main
struct MedataWidgetBundle: WidgetBundle {
    var body: some Widget {
        CaptureControl()
        LogDoseControl()
        LogCarbsControl()
    }
}

struct CaptureControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "rtob.MeData.control.capture") {
            ControlWidgetButton(action: CaptureIntent()) {
                Label("Capture", systemImage: "camera")
            }
        }
        .displayName("Capture")
    }
}

struct LogDoseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "rtob.MeData.control.logDose") {
            ControlWidgetButton(action: LogDoseIntent()) {
                Label("Log dose", systemImage: "syringe")
            }
        }
        .displayName("Log dose")
    }
}

struct LogCarbsControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "rtob.MeData.control.logCarbs") {
            ControlWidgetButton(action: LogCarbsIntent()) {
                Label("Log carbs", systemImage: "fork.knife")
            }
        }
        .displayName("Log carbs")
    }
}
