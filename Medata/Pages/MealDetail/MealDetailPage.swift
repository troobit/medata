import Foundation
import SwiftUI

/// What Records and the Graph push to open a meal (records 9.6, 11.12).
struct MealDetailLink: Hashable {
    let meal: UUID
}

/// Meal detail. Empty until the estimation spec fills it; the name is shown so the UI tests can find the page.
struct MealDetailPage: View {
    let meal: UUID

    var body: some View {
        Text("Meal detail")
            .accessibilityIdentifier("MealDetailPage")
    }
}
