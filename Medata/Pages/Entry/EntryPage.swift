import Navigation
import SwiftUI

/// Empty until the records spec fills it. It shows its mode's name so a test can read it.
struct EntryPage: View {
    let mode: EntryMode

    var body: some View {
        Text(name)
            .accessibilityIdentifier("page.entry")
    }

    private var name: String {
        switch mode {
        case .intake: "Intake"
        case .carbohydrate: "Carbohydrate"
        case .insulin: "Insulin"
        case .glucose: "Glucose"
        case .activity: "Activity"
        }
    }
}
