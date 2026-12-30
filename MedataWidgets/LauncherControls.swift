import Launchers
import SwiftUI
import WidgetKit

// The three launchers as Control Centre and Lock Screen controls (platform 7.1, voice 10.3). Each runs its intent
// in the app, which opens the destination as the matching link does (7.2).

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

struct SpeakControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "rtob.MeData.control.speak") {
            ControlWidgetButton(action: SpeakIntent()) {
                Label("Speak", systemImage: "microphone")
            }
        }
        .displayName("Speak")
    }
}
