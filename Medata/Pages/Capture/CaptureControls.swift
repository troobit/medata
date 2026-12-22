import Estimation
import SwiftUI
import Tokens
import UIKit

/// The shutter: a 76 pt custom button (`components.md`, Custom elements). It is drawn dimmed while
/// the gate fails but still takes the tap, which shows the chip (2.2); `disabled` turns it off.
struct ShutterButton: View {
    let ready: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(Color.captureChromeText, lineWidth: 4)
                Circle().fill(Color.captureChromeText).padding(Spacing.s)
            }
            .frame(width: 76, height: 76)
            .opacity(ready ? 1 : 0.4)
            .animation(Motion.shutterPulse, value: ready)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Shutter")
        .accessibilityValue(ready ? "ready" : "blocked")
        .accessibilityIdentifier("CaptureShutter")
    }
}

/// The bubble level (1.3): the bubble sits off centre by the tilt's distance from the awaited
/// photo's target, and turns `indicatorGood` within ±5°. It gates nothing.
struct LevelView: View {
    let tilt: Double
    let awaiting: PhotoRole
    /// The tilt, either side of the target, at which the bubble reaches the end of the track.
    private static let span = 20.0

    var body: some View {
        let level = Level(tilt: tilt, awaiting: awaiting)
        let offset = max(-1, min(1, (tilt - Tilt.target(for: awaiting)) / Self.span))
        GeometryReader { proxy in
            let travel = (proxy.size.width - proxy.size.height) / 2
            ZStack {
                Capsule().strokeBorder(Color.captureChromeText.opacity(0.6), lineWidth: 1)
                Rectangle().fill(Color.captureChromeText.opacity(0.6)).frame(width: 1)
                Circle()
                    .fill(level == .onTarget ? Color.indicatorGood : Color.captureChromeText)
                    .padding(Spacing.xs)
                    .frame(width: proxy.size.height)
                    .offset(x: offset * travel)
            }
        }
        .frame(width: 120, height: 24)
        .accessibilityElement()
        .accessibilityLabel("Level")
        .accessibilityValue(level == .onTarget ? "on target" : "off target")
        .accessibilityIdentifier("CaptureLevel")
    }
}

/// A line of data over the camera in a glass capsule: the telemetry line and the status
/// (`components.md`, Telemetry and status capsules).
struct CaptureCapsule: View {
    let text: String
    var symbol: String?

    var body: some View {
        Group {
            if let symbol {
                Label(text, systemImage: symbol)
            } else {
                Text(text)
            }
        }
        .font(.tag)
        .monospacedDigit()
        .foregroundStyle(Color.captureChromeText)
        .padding(.horizontal, Spacing.m)
        .padding(.vertical, Spacing.s)
        .glassEffect()
    }
}

/// The top-down photo held for the oblique, with `Nadir` (2.4).
struct HeldThumbnail: View {
    let frame: CapturedFrame

    var body: some View {
        VStack(spacing: Spacing.xs) {
            if let image = CapturedPhoto.image(frame.photo, orientation: frame.displayOrientation) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 56, height: 56)
                    .clipShape(.rect(cornerRadius: Spacing.s))
            }
            Text(CaptureCopy.nadir)
                .font(.tag)
                .foregroundStyle(Color.captureChromeText)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("CaptureHeldTop")
    }
}

/// A taken photo as it is drawn: decoded, and turned upright by the frame's display orientation.
/// Its pixels stay in sensor orientation.
enum CapturedPhoto {
    static func image(_ data: Data, orientation: Estimation.Orientation) -> UIImage? {
        guard let cgImage = UIImage(data: data)?.cgImage else { return nil }
        let turned: UIImage.Orientation = switch orientation {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        }
        return UIImage(cgImage: cgImage, scale: 1, orientation: turned)
    }
}
