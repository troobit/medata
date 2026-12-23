import Estimation
import Records
import SwiftUI
import Tokens

/// `corrected`, after a meal's total while a correction by the user is in effect (estimation 11.5).
/// The same element on the review, meal detail, the Records row and the Graph's Day list.
struct CorrectedMarker: View {
    var body: some View {
        Text(MealText.corrected)
            .font(.tag)
            .foregroundStyle(Color.textSecondary)
            .accessibilityIdentifier("CorrectedMarker")
    }
}

/// A remote model's tag, lowercase and verbatim (estimation 12.11). Plain text, not a control.
struct ModelTag: View {
    let tag: String

    var body: some View {
        Text(tag)
            .font(.tag.monospaced())
            .foregroundStyle(Color.textSecondary)
            .accessibilityIdentifier("ModelTag")
    }
}

/// A meal's markers as its event's summary holds them, for the rows that read the event (estimation 8.7).
nonisolated struct MealMarkers: Equatable {
    var corrected = false
    var tag: String?

    init(corrected: Bool = false, tag: String? = nil) {
        self.corrected = corrected
        self.tag = tag
    }

    init(_ event: Event) {
        guard event.type == .meal else { return }
        if case .bool(let corrected) = event.detail["corrected"] { self.corrected = corrected }
        if case .string(let tag) = event.detail["tag"] { self.tag = tag }
    }

    /// As the working of a dose lists them.
    var words: [String] {
        (corrected ? [MealText.corrected] : []) + (tag.map { [$0] } ?? [])
    }
}

/// A signal of the estimate, as its own row: a symbol with text (estimation 7.5).
struct SignalRow: View {
    let signal: Signal

    var body: some View {
        Label(MealText.signal(signal), systemImage: "exclamationmark.triangle")
            .font(.secondaryValue)
            .foregroundStyle(Color.textSecondary)
            .accessibilityIdentifier("SignalRow.\(signal.rawValue)")
    }
}
