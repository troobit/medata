import Estimation
import SwiftUI
import Tokens

/// The chrome over the live camera: the path control and the photo waited for at the top; the
/// status, telemetry, level, held top-down, shutter and torch at the bottom. `disabled` turns off
/// the shutter, path control and torch (1.7, 7.2).
struct LiveControls: View {
    let model: CaptureModel
    let disabled: Bool

    var body: some View {
        VStack(spacing: Spacing.m) {
            GlassEffectContainer {
                VStack(spacing: Spacing.s) {
                    Picker("Path", selection: path) {
                        ForEach(CapturePath.allCases, id: \.self) { Text(CaptureCopy.path($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(disabled)
                    .accessibilityIdentifier("CapturePath")
                    if let awaiting = model.flow.awaiting {
                        CaptureCapsule(text: Self.awaited(awaiting, path: model.flow.path))
                            .accessibilityIdentifier("CaptureAwaited")
                    }
                }
            }
            Spacer()
            GlassEffectContainer {
                VStack(spacing: Spacing.s) {
                    if let status = model.status {
                        CaptureCapsule(text: CaptureCopy.status(status))
                            .accessibilityIdentifier("CaptureStatus")
                    }
                    CaptureCapsule(text: CaptureCopy.telemetry(tilt: model.readings?.tilt, distance: model.readings?.distance))
                        .accessibilityIdentifier("CaptureTelemetry")
                    if let readings = model.readings, let awaiting = model.flow.awaiting {
                        LevelView(tilt: readings.tilt, awaiting: awaiting)
                    }
                    bottomRow
                }
            }
        }
        .padding(Spacing.m)
    }

    private var bottomRow: some View {
        HStack {
            Group {
                if case .live(_, let held?) = model.flow.state {
                    HeldThumbnail(frame: held.frame)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity)
            ShutterButton(ready: model.shutterReady && !disabled, action: model.shutterTapped)
                .disabled(disabled)
            Toggle(isOn: torch) {
                Label(CaptureCopy.torch, systemImage: "flashlight.on.fill")
            }
            .toggleStyle(.button)
            .buttonStyle(.glass)
            .disabled(disabled)
            .accessibilityIdentifier("CaptureTorch")
            .accessibilityValue(model.torchOn ? "on" : "off")
            .frame(maxWidth: .infinity)
        }
    }

    private var path: Binding<CapturePath> {
        Binding { model.flow.path } set: { model.choosePath($0) }
    }

    private var torch: Binding<Bool> {
        Binding { model.torchOn } set: { model.setTorch($0) }
    }

    /// `2-VIEW · OBLIQUE` carries its target (`capture.md`).
    private static func awaited(_ role: PhotoRole, path: CapturePath) -> String {
        let name = CaptureCopy.awaited(role, path: path)
        return role == .oblique ? "\(name) · \(CaptureCopy.target)" : name
    }
}
