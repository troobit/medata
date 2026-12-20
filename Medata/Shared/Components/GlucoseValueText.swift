import SwiftUI
import Tokens
import WidgetShared

/// A glucose value in its status colour (glucose 9.4; `visual/components.md`): red below the
/// target range, green within it, amber above it, however old the reading is. The colour is all
/// the status changes; nothing is added to the value (9.6). Home draws it from `GlucoseDisplay`,
/// and Records' glucose rows from their value line. The font is the caller's.
struct GlucoseValueText: View {
    let text: String
    let status: GlucoseStatus?

    init(_ text: String, status: GlucoseStatus?) {
        self.text = text
        self.status = status
    }

    var body: some View {
        Text(text)
            .foregroundStyle(Self.colour(status))
    }

    /// The status token; with no reading, the primary text colour.
    static func colour(_ status: GlucoseStatus?) -> Color {
        switch status {
        case .low: .glucoseLow
        case .inRange: .glucoseInRange
        case .high: .glucoseHigh
        case nil: .textPrimary
        }
    }
}
