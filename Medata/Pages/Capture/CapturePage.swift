import Estimation
import Navigation
import SwiftUI
import Tokens
import UIKit

/// Capture: the live camera, the shutter and what follows a photo (estimation 1, 2 and 7). The
/// camera is the content; the chrome over it carries data only. Every decision is the model's flow.
struct CapturePage: View {
    let model: CaptureModel
    /// Given a meal's identifier once `Record` has written it; dosing may then open the insulin sheet (9.5).
    let recorded: (UUID) -> Void

    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(MealServices.self) private var meals: MealServices?

    var body: some View {
        ZStack {
            Color.captureBackground.ignoresSafeArea()
            preview
            content
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("CapturePage")
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: reviewShown) { review }
        .task {
            model.close = { dismiss() }
            await model.appeared()
        }
        .onChange(of: scenePhase) { model.sceneActive(scenePhase == .active) }
        .onChange(of: model.holdsWork, initial: true) { router.setHoldsWork(model.holdsWork, for: .capture) }
        .onGeometryChange(for: CGSize.self, of: \.size) { _ in model.orientationChanged(Self.orientation) }
    }

    // MARK: the camera

    /// The live camera, or the frozen photos once the last is taken.
    @ViewBuilder private var preview: some View {
        ZStack {
            if model.flow.state == .denied {
                // No camera runs without access.
                EmptyView()
            } else if let session = model.source?.session {
                CameraPreview(session: session)
            } else if let still = model.source?.still {
                Image(decorative: still, scale: 1)
                    .resizable()
                    .scaledToFit()
            }
            if !model.frozen.isEmpty {
                HStack(spacing: 0) {
                    ForEach(model.frozen) { photo in
                        Image(uiImage: photo.image)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                    }
                }
            }
        }
        .ignoresSafeArea()
        // Blurred and dimmed under the estimating state and a refusal (2.5, 7.2).
        .blur(radius: covered ? Spacing.m : 0)
        .overlay { if covered { Color.captureScrim.ignoresSafeArea() } }
        .accessibilityHidden(true)
    }

    private var covered: Bool {
        switch model.flow.state {
        case .estimating, .refused: true
        case .denied, .live, .taking, .review: false
        }
    }

    // MARK: what is over it

    @ViewBuilder private var content: some View {
        switch model.flow.state {
        case .denied:
            PermissionNotice(.denied, receivedData: false, deniedLine: CaptureCopy.denied)
                .foregroundStyle(Color.captureChromeText)
            chrome(awaiting: .topDown, heldTop: false, enabled: false, live: false)
        case .live(let awaiting, let heldTop), .taking(let awaiting, let heldTop):
            chrome(awaiting: awaiting, heldTop: heldTop != nil, enabled: model.unavailable == nil)
        case .estimating(_, let phase):
            EstimatingOverlay(step: phase.stepText)
        case .refused(let refusal, _):
            RefusalOverlay(
                refusal: refusal, offersTwoView: model.path == .oneView, retry: model.retry,
                useTwoView: { model.send(.useTwoView) }, cancel: { model.send(.cancel) }
            )
        case .review:
            EmptyView()
        }
    }

    /// The controls over the live camera. With `enabled` false only `Close` works (1.7).
    /// With `live` false there is no camera to read, so the level and the telemetry line are not shown.
    private func chrome(awaiting: PhotoRole, heldTop: Bool, enabled: Bool, live: Bool = true) -> some View {
        VStack(spacing: Spacing.m) {
            GlassEffectContainer {
                HStack(spacing: Spacing.m) {
                    Picker("Capture path", selection: Binding(get: { model.path }, set: model.choose)) {
                        ForEach(CapturePath.allCases, id: \.self) { Text(CaptureCopy.path($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("CapturePath")
                    Toggle(CaptureCopy.torch, isOn: Binding(get: { model.torchOn }, set: model.setTorch))
                        .toggleStyle(.button)
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("CaptureTorch")
                }
            }
            .disabled(!enabled)
            if model.path == .twoView {
                CaptureCapsule(text: CaptureCopy.awaiting(awaiting, path: model.path))
                    .accessibilityIdentifier("CaptureAwaiting")
            }
            if let unavailable = model.unavailable {
                RefusalNotice(refusal: unavailable)
            } else if let status = model.status, enabled {
                CaptureCapsule(text: status.text)
                    .accessibilityIdentifier("CaptureStatus")
            }
            Spacer()
            if heldTop, let top = model.heldTop {
                // The top-down photo already taken (2.4).
                VStack(spacing: Spacing.xs) {
                    Image(uiImage: top.image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: Spacing.xxl * 2, height: Spacing.xxl * 2)
                        .clipShape(.rect(cornerRadius: Spacing.s))
                    Text(CaptureCopy.nadir)
                        .font(.tag)
                        .foregroundStyle(Color.captureChromeText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("CaptureNadir")
            }
            if live {
                LevelView(tilt: model.tilt, awaiting: awaiting)
                CaptureCapsule(text: CaptureCopy.telemetry(tilt: model.tilt, distance: model.distance))
                    .accessibilityIdentifier("CaptureTelemetry")
            }
            ShutterButton(enabled: enabled && model.shutterEnabled, action: model.shutterTapped)
                .disabled(!enabled)
        }
        .padding(Spacing.m)
    }

    // MARK: the review

    private var reviewShown: Binding<Bool> {
        Binding(
            get: { if case .review = model.flow.state { true } else { false } },
            set: { if !$0 { model.send(.retake) } }
        )
    }

    /// The review reads the draft and nothing of the camera (9.9).
    @ViewBuilder private var review: some View {
        if case .review(let draft) = model.flow.state, let meals {
            MealReviewPage(draft: draft, services: meals, logEntry: model.logEntry, send: model.send) { meal in
                model.services.observers.mealRecorded(attempt: meal)
                recorded(meal)
            }
            .id(draft.input.attempt)
        }
    }

    /// How a frame in sensor orientation is turned to be shown upright, as the interface stands.
    private static var orientation: Estimation.Orientation {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return switch scene?.effectiveGeometry.interfaceOrientation {
        case .landscapeRight: .up
        case .landscapeLeft: .down
        case .portraitUpsideDown: .left
        default: .right
        }
    }
}
