import SwiftUI

/// Meal detail, pushed by a meal's row on Records and the Graph. Empty until the estimation spec
/// fills it; the name is shown so the UI tests can find the page.
struct MealDetailPage: View {
    /// The meal's event.
    let meal: UUID

    var body: some View {
        Text("Meal detail")
            .accessibilityIdentifier("MealDetailPage")
    }
}
