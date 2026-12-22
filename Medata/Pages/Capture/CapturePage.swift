import Estimation
import Navigation
import Platform
import SwiftUI
import Tokens

/// Capture (estimation sections 1, 2 and 7; copy from `specs/platform/visual/pages/capture.md` and
/// `capture-error.md`). The camera preview is the content; the chrome over it carries data only.
/// The model is made when the page first appears, so a view update does not make a camera.
struct CapturePage: View {
    let services: CaptureServices
    /// What the review records through; nil where the database is not open.
    let meals: MealServices?
    /// Given each meal's identifier once it is recorded (estimation 9.5, dosing 8.6).
    let recorded: (UUID) -> Void
    @State private var model: CaptureModel?

    var body: some View {
        ZStack {
            Color.captureBackground.ignoresSafeArea()
            if let model {
                CaptureScreen(model: model, meals: meals, recorded: recorded)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("CapturePage")
        .onAppear {
            if model == nil {
                model = CaptureModel(services: services, source: services.makeSource())
            }
        }
    }
}

private struct CaptureScreen: View {
    let model: CaptureModel
    let meals: MealServices?
    let recorded: (UUID) -> Void
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            CameraPreview(source: model.source)
                .ignoresSafeArea()
            content
        }
        .task { await model.appeared() }
        .onDisappear { model.disappeared() }
        .onChange(of: scenePhase) { model.sceneChanged(to: scenePhase) }
        .onChange(of: model.flow.holdsWork, initial: true) { router.setHoldsWork(model.flow.holdsWork, for: .capture) }
        .onChange(of: model.closings) { dismiss() }
        .sensoryFeedback(.warning, trigger: model.warnings)
        .navigationDestination(isPresented: reviewShown) { review }
    }

    @ViewBuilder
    private var review: some View {
        if case .review(let draft) = model.flow.state, let meals {
            MealReviewPage(draft: draft, meals: meals, send: model.send, recorded: recorded)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.flow.state {
        case .denied:
            ZStack {
                PermissionNotice(.denied, receivedData: false, deniedLine: CaptureCopy.deniedLine)
                LiveControls(model: model, disabled: true)
            }
        case .live, .taking:
            ZStack {
                if model.unavailable {
                    RefusalPair(refusal: .error(kind: model.failure))
                }
                LiveControls(model: model, disabled: model.unavailable)
            }
        case .estimating(let estimating):
            EstimatingOverlay(frames: Self.frames(held: estimating.held, input: estimating.input), step: estimating.phase.text)
        case .refused(let refusal, let held, let frame):
            RefusalOverlay(refusal: refusal, frames: [held?.frame, frame].compactMap { $0 }, path: model.flow.path, send: model.send)
        case .review:
            Color.clear
        }
    }

    /// The review is pushed when the flow reaches it, and leaving it is `Retake` (9.6).
    private var reviewShown: Binding<Bool> {
        Binding {
            if case .review = model.flow.state { true } else { false }
        } set: { shown in
            if !shown { model.send(.retake) }
        }
    }

    /// The photos taken so far: the held top-down until the last photo arrives, then the input's.
    private static func frames(held: HeldTop?, input: CaptureInput?) -> [CapturedFrame] {
        guard let input else { return [held?.frame].compactMap { $0 } }
        return [input.top, input.oblique].compactMap { $0 }
    }
}
