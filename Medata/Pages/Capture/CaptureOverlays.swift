import Estimation
import SwiftUI
import Tokens
import UIKit

/// The photos of a capture, frozen, blurred and dimmed under an overlay (2.5, 7.2).
struct FrozenPhotos: View {
    let frames: [CapturedFrame]

    var body: some View {
        ZStack {
            Color.captureBackground
            HStack(spacing: 0) {
                ForEach(frames, id: \.role) { frame in
                    if let image = CapturedPhoto.image(frame.photo, orientation: frame.displayOrientation) {
                        FilledImage(image: image)
                    }
                }
            }
            .blur(radius: Spacing.m)
            Color.captureScrim
        }
        .ignoresSafeArea()
    }
}

/// While an estimate runs: the frozen photos, the estimating mark, `Estimating` and the step in
/// progress (2.5; platform 9.6). Every control but `Close` is hidden.
struct EstimatingOverlay: View {
    let frames: [CapturedFrame]
    let step: String

    var body: some View {
        ZStack {
            FrozenPhotos(frames: frames)
            VStack(spacing: Spacing.m) {
                EstimatingMark()
                    .frame(width: 96, height: 96)
                Text(CaptureCopy.estimating)
                    .font(.row)
                    .accessibilityIdentifier("CaptureEstimating")
                Text(step)
                    .font(.tag)
                    .accessibilityIdentifier("CaptureStep")
            }
            .foregroundStyle(Color.captureChromeText)
        }
    }
}

/// A refusal or failure on the frozen photo: its chip and hint and the ways out (7.2, 7.3).
struct RefusalOverlay: View {
    let refusal: Refusal
    let frames: [CapturedFrame]
    let path: CapturePath
    let send: (CaptureFlow.Event) -> Void

    var body: some View {
        ZStack {
            FrozenPhotos(frames: frames)
            VStack(spacing: Spacing.l) {
                RefusalPair(refusal: refusal)
                GlassEffectContainer {
                    HStack(spacing: Spacing.s) {
                        button(CaptureCopy.retry, event: .retry, identifier: "RefusalRetry")
                        if path == .oneView {
                            button(CaptureCopy.twoView, event: .useTwoView, identifier: "RefusalTwoView")
                        }
                        button(CaptureCopy.cancel, event: .cancel, identifier: "RefusalCancel")
                    }
                }
            }
            .padding(Spacing.m)
        }
    }

    private func button(_ title: String, event: CaptureFlow.Event, identifier: String) -> some View {
        Button(title) { send(event) }
            .buttonStyle(.glass)
            .accessibilityIdentifier(identifier)
    }
}

/// The chip, with its warning symbol and colour, and the hint (`capture-error.md`). The `error`
/// hint leads with the shrug symbol.
struct RefusalPair: View {
    let refusal: Refusal

    var body: some View {
        let copy = CaptureCopy.refusal(refusal)
        VStack(spacing: Spacing.s) {
            Label(copy.chip, systemImage: "exclamationmark.triangle.fill")
                .font(.tag)
                .foregroundStyle(Color.indicatorWarn)
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, Spacing.s)
                .glassEffect()
                .accessibilityIdentifier("RefusalChip")
            Group {
                if case .error = refusal {
                    Label(copy.hint, systemImage: CaptureCopy.errorSymbol)
                } else {
                    Text(copy.hint)
                }
            }
            .font(.bodyCopy)
            .foregroundStyle(Color.captureChromeText)
            .accessibilityIdentifier("RefusalHint")
        }
    }
}

/// An image filling the space it is offered, cropped to it. The image does not size the layout.
struct FilledImage: View {
    let image: UIImage

    var body: some View {
        Color.clear
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
    }
}
