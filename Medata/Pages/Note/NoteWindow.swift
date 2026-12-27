import Navigation
import Platform
import SwiftUI
import Tokens
import Training
import UIKit

/// The note affordance (training 10.1): a window of its own above the app's, so it is there over
/// tabs, pushed pages, sheets and the capture cover, and in no picture of them. The note sheet is
/// presented in it, and what is beneath is neither closed nor laid out again (10.10).
final class NoteWindow {
    let screens = NoteScreens()
    /// The note being written.
    private(set) var note: NoteModel?
    private var window: UIWindow?
    /// The app's own window, while a note is written over it.
    private weak var beneath: UIWindow?

    /// Puts the affordance over all the scene shows.
    func show(in scene: UIWindowScene, router: AppRouter, store: NoteStore) {
        guard window == nil else { return }
        let window = AffordanceWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = AffordanceController { [weak self] in self?.raise(router: router, store: store) }
        // Shown and not made key: the keyboard stays with the app's window.
        window.isHidden = false
        self.window = window
    }

    func hide() {
        window?.isHidden = true
        window = nil
    }

    /// The affordance's tap. The screen is read and drawn before the sheet is presented (10.2, 10.7).
    func raise(router: AppRouter, store: NoteStore) {
        guard note == nil, let window, let beneath = window.windowScene?.keyWindow, let screen = screens.topmost else { return }
        let raised = NoteModel.Raised(
            at: .now, screen: screen.path, link: screen.link, screenshot: NoteScreenshot.take(of: beneath, camera: screen.camera?.cameraImage())
        )
        let note = NoteModel(raised: raised, store: store)
        self.note = note
        self.beneath = beneath
        router.present(pageSheet: NoteSheet.sheetName)
        // A link waits for the sheet to close (platform 6.10).
        router.setHoldsWork(true, for: .pageSheet(NoteSheet.sheetName))
        let sheet = UIHostingController(rootView: NoteSheet(model: note).onDisappear { [weak self] in self?.closed(router: router) })
        sheet.sheetPresentationController?.detents = [.medium(), .large()]
        window.rootViewController?.present(sheet, animated: true)
        // VoiceOver takes a sheet as modal in its own window only.
        beneath.accessibilityElementsHidden = true
        window.makeKey()
    }

    /// The sheet has closed, saved or not. The app's window has the keyboard again.
    private func closed(router: AppRouter) {
        note?.dictation.cancel()
        note = nil
        beneath?.accessibilityElementsHidden = false
        beneath?.makeKey()
        router.didDismiss(.pageSheet(NoteSheet.sheetName))
    }
}

/// Takes the touches on the affordance and on a sheet it presents, and lets every other through to the app.
private final class AffordanceWindow: UIWindow {
    /// The keyboard follows the key window, so this is one only while its sheet is open.
    override var canBecomeKey: Bool { rootViewController?.presentedViewController != nil }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self || hit === rootViewController?.view ? nil : hit
    }
}

private final class AffordanceController: UIViewController {
    private let tapped: () -> Void
    private let button: UIButton
    /// Where the button is, as a fraction of the room it has to move in, so it holds when the phone turns.
    /// It starts at the left edge, a third of the way down: clear of the toolbar, the keyboard and the shutter.
    private var place = CGPoint(x: 0, y: 1 / 3)
    private var gripped = CGPoint.zero

    init(tapped: @escaping () -> Void) {
        self.tapped = tapped
        var configuration = UIButton.Configuration.glass()
        configuration.image = UIImage(systemName: "square.and.pencil")
        button = UIButton(configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        button.addAction(UIAction { [weak self] _ in self?.tapped() }, for: .primaryActionTriggered)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        button.accessibilityLabel = "Note"
        button.accessibilityIdentifier = "NoteAffordance"
        button.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged)))
        view.addSubview(button)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let fitted = button.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let size = CGSize(width: max(fitted.width, 44), height: max(fitted.height, 44))
        let room = room(for: size)
        button.frame = CGRect(
            origin: CGPoint(x: room.minX + place.x * room.width, y: room.minY + place.y * room.height), size: size
        )
    }

    /// The room the button's top left corner has: the safe area with a small gap at each side, less the button's own size.
    private func room(for size: CGSize) -> CGRect {
        let area = view.safeAreaLayoutGuide.layoutFrame.insetBy(dx: Spacing.xs, dy: 0)
        return CGRect(x: area.minX, y: area.minY, width: max(area.width - size.width, 0), height: max(area.height - size.height, 0))
    }

    /// The button follows the finger from where it was gripped and stays where it is let go.
    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began { gripped = button.frame.origin }
        let room = room(for: button.bounds.size)
        let translation = pan.translation(in: view)
        let x = min(max(gripped.x + translation.x, room.minX), room.maxX)
        let y = min(max(gripped.y + translation.y, room.minY), room.maxY)
        place = CGPoint(x: room.width > 0 ? (x - room.minX) / room.width : 0, y: room.height > 0 ? (y - room.minY) / room.height : 0)
        button.frame.origin = CGPoint(x: x, y: y)
    }
}

/// Shows the affordance over the app while developer mode is on, and takes each page's name for a note.
struct NoteAffordance: ViewModifier {
    @Environment(AppRouter.self) private var router
    @Environment(DeveloperMode.self) private var developerMode
    @Environment(TrainingServices.self) private var training
    @State private var window = NoteWindow()

    func body(content: Content) -> some View {
        content
            .environment(window.screens)
            .onChange(of: developerMode.isOn, initial: true) {
                let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
                if developerMode.isOn, let scene {
                    window.show(in: scene, router: router, store: training.notes)
                } else {
                    window.hide()
                }
            }
    }
}
