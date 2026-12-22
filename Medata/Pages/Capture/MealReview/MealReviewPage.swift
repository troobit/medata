import SwiftUI

/// The meal review (estimation section 9). Empty until task 18 fills it; its name is shown so the
/// UI tests can find the page. Going back from it is `Retake`.
struct MealReviewPage: View {
    var body: some View {
        Text("Review")
            .accessibilityIdentifier("MealReviewPage")
    }
}
