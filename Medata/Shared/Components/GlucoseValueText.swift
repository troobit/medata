import SwiftUI
import Tokens
import WidgetShared

/// A glucose value in its status colour (glucose 9.4; `visual/components.md`, Shared elements):
/// red below the target range, green within it, amber above it, however old the reading is. The
/// status changes the colour and adds nothing else (9.6). Home draws the current glucose with it
/// and Records the value on each glucose row.
struct GlucoseValueText: View {
    let text: String
    let status: GlucoseStatus?

    /// The current glucose: the value alone, or `—` while no reading is stored.
    init(_ display: GlucoseDisplay) {
        self.init(display.value, status: display.status)
    }

    /// A value a surface words itself, as a Records row does with the unit.
    init(_ text: String, status: GlucoseStatus?) {
        self.text = text
        self.status = status
    }

    var colour: Color {
        switch status {
        case .low: .glucoseLow
        case .inRange: .glucoseInRange
        case .high: .glucoseHigh
        case nil: .textPrimary
        }
    }

    var body: some View {
        Text(text)
            .foregroundStyle(colour)
    }
}
