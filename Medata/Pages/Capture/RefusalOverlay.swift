import Estimation
import SwiftUI
import Tokens

/// The chip and hint of each refusal (`capture-error.md`).
nonisolated enum RefusalCopy {
    static let retry = "Retry"
    static let twoView = "2-view"
    static let cancel = "Cancel"
    static let noReason = "no reason given"
    /// The symbol the `error` case's hint leads with: a shrug.
    static let errorSymbol = "figure.arms.open"

    static func chip(_ refusal: Refusal) -> String {
        guard case .reason(let reason) = refusal else { return "error" }
        return switch reason {
        case .tooTilted: "too tilted"
        case .trackingLost: "tracking lost"
        case .noFood: "no food"
        case .noSurface: "no surface"
        case .unevenSurface: "uneven surface"
        case .noScale: "no scale"
        case .noCard: "no card"
        case .noVolume: "no volume"
        }
    }

    static func hint(_ refusal: Refusal) -> String {
        switch refusal {
        case .reason(let reason):
            switch reason {
            case .tooTilted: "Target 25°"
            case .trackingLost: "Retake second photo"
            case .noFood: "Show the meal clearly"
            case .noSurface, .unevenSurface: "Use a flat surface"
            case .noScale: "Use two-view mode"
            case .noCard: "Lay a card by the plate"
            case .noVolume: "Retake the photo"
            }
        case .error(let kind):
            kind.map(words) ?? noReason
        }
    }

    /// A failure's kind in at most three words: `depth_completion.timeout` reads `depth completion timeout`.
    static func words(_ kind: String) -> String {
        let words = kind.split { $0 == "." || $0 == "_" || $0 == " " }.prefix(3).joined(separator: " ")
        return words.isEmpty ? noReason : words
    }
}

/// A refusal's chip and hint.
struct RefusalNotice: View {
    let refusal: Refusal

    var body: some View {
        VStack(spacing: Spacing.s) {
            Label(RefusalCopy.chip(refusal), systemImage: "exclamationmark.triangle.fill")
                .font(Font.row)
                .foregroundStyle(Color.indicatorWarn)
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, Spacing.s)
                .glassEffect()
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("RefusalChip")
            HStack(spacing: Spacing.s) {
                // The `error` case's hint leads with a symbol.
                if case .error = refusal {
                    Image(systemName: RefusalCopy.errorSymbol)
                        .accessibilityHidden(true)
                }
                Text(RefusalCopy.hint(refusal))
                    .accessibilityIdentifier("RefusalHint")
            }
            .font(.bodyCopy)
            .foregroundStyle(Color.captureChromeText)
        }
    }
}

/// A refusal over the frozen photo, with the ways out (7.2, 7.3).
struct RefusalOverlay: View {
    let refusal: Refusal
    /// `2-view` is offered for a 1-view capture only.
    let offersTwoView: Bool
    let retry: () -> Void
    let useTwoView: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: Spacing.l) {
            RefusalNotice(refusal: refusal)
            GlassEffectContainer {
                HStack(spacing: Spacing.m) {
                    // The tint is white here, so the prominent button's label takes the ground's colour.
                    Button(action: retry) { Text(RefusalCopy.retry).foregroundStyle(Color.captureBackground) }
                        .buttonStyle(.glassProminent)
                        .accessibilityIdentifier("RefusalRetry")
                    if offersTwoView {
                        Button(RefusalCopy.twoView, action: useTwoView)
                            .buttonStyle(.glass)
                            .accessibilityIdentifier("RefusalTwoView")
                    }
                    Button(RefusalCopy.cancel, action: cancel)
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("RefusalCancel")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("RefusalOverlay")
    }
}
