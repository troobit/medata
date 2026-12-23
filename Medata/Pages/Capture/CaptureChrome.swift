import Estimation
import SwiftUI
import Tokens

/// The copy of the capture surface (`capture.md`).
nonisolated enum CaptureCopy {
    static let torch = "Torch"
    static let nadir = "Nadir"
    static let denied = "Camera access denied"

    static func path(_ path: CapturePath) -> String {
        path == .oneView ? "1-VIEW" : "2-VIEW"
    }

    /// The photo being waited for.
    static func awaiting(_ role: PhotoRole, path: CapturePath) -> String {
        switch (path, role) {
        case (.oneView, _): "1-VIEW"
        case (.twoView, .topDown): "2-VIEW · NADIR"
        case (.twoView, .oblique): "2-VIEW · OBLIQUE"
        }
    }

    /// `tilt 1.8° · dist 34 cm`: the tilt to one decimal and the distance in whole centimetres (1.4).
    static func telemetry(tilt: Double, distance: Double?) -> String {
        let centimetres = distance.map { String(Int(($0 / 10).rounded())) } ?? "–"
        return "tilt \(String(format: "%.1f", tilt))° · dist \(centimetres) cm"
    }
}

/// A capsule of system glass over the camera: the telemetry line, the status and the photo awaited.
struct CaptureCapsule: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.tag.monospacedDigit())
            .foregroundStyle(Color.captureChromeText)
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.s)
            .glassEffect()
    }
}

/// The level (1.3): a bubble that sits in its ring within ±5° of the awaited photo's target.
struct LevelView: View {
    static let onTarget = "on target"
    static let offTarget = "off target"

    let tilt: Double
    let awaiting: PhotoRole

    private var isOnTarget: Bool { Level.onTarget(tilt: tilt, awaiting: awaiting) }

    var body: some View {
        let colour = isOnTarget ? Color.indicatorGood : Color.captureChromeText
        // The bubble leaves the ring's centre by a point for each degree off the target, up to the ring's edge.
        let off = max(-Spacing.l, min(Spacing.l, tilt - awaiting.targetTilt))
        ZStack {
            Circle().stroke(colour, lineWidth: 2)
            Circle().fill(colour)
                .frame(width: Spacing.m, height: Spacing.m)
                .offset(y: off)
        }
        .frame(width: Spacing.xxl + Spacing.m, height: Spacing.xxl + Spacing.m)
        .accessibilityElement()
        .accessibilityLabel("Level")
        .accessibilityValue(isOnTarget ? Self.onTarget : Self.offTarget)
        .accessibilityIdentifier("CaptureLevel")
    }
}

/// The shutter: a 76 pt custom button (`components.md`, Custom elements). A tap always reaches the
/// flow, which blocks it with a chip while a condition fails (2.2); `enabled` only draws it so.
struct ShutterButton: View {
    static let side: CGFloat = 76

    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().stroke(Color.captureChromeText, lineWidth: Spacing.xs)
                Circle().fill(Color.captureChromeText)
                    .padding(Spacing.s)
            }
            .frame(width: Self.side, height: Self.side)
            .opacity(enabled ? 1 : 0.4)
            .contentShape(.circle)
        }
        .buttonStyle(ShutterStyle())
        .accessibilityLabel("Shutter")
        .accessibilityValue(enabled ? "enabled" : "disabled")
        .accessibilityIdentifier("CaptureShutter")
    }

    private struct ShutterStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.92 : 1)
                .animation(Motion.shutterPulse, value: configuration.isPressed)
        }
    }
}
