import SwiftUI
import Training
import UIKit

/// The pages showing, the topmost last, so a note can say what it was raised from (training 10.7,
/// 10.8). Each page reports itself, since a sheet's preferences do not reach the view that presented it.
@Observable final class NoteScreens {
    struct Screen {
        /// The page's path in the inventory; an entry sheet's ends in its mode.
        var path: String
        /// What a note raised from the page is about, with the estimate as it is displayed.
        var link: Note.Link?
        weak var camera: (any NoteScreenshotSource)?
    }

    @ObservationIgnored private var showing: [(page: UUID, screen: Screen)] = []

    var topmost: Screen? { showing.last?.screen }

    func appeared(_ page: UUID, _ screen: Screen) {
        disappeared(page)
        showing.append((page, screen))
    }

    func changed(_ page: UUID, to screen: Screen) {
        guard let index = showing.firstIndex(where: { $0.page == page }) else { return }
        showing[index].screen = screen
    }

    func disappeared(_ page: UUID) {
        showing.removeAll { $0.page == page }
    }
}

/// A page whose camera a picture of the view hierarchy leaves out (training 10.2).
protocol NoteScreenshotSource: AnyObject {
    /// The camera's image as it stands, level with the interface; nothing where the page shows no live camera.
    func cameraImage() -> UIImage?
}

extension View {
    /// Names the page for a note raised from it: its path in the inventory, and on a meal or a
    /// capture refusal what the note is about.
    func noteScreen(_ path: String, context: Note.Link? = nil, camera: (any NoteScreenshotSource)? = nil) -> some View {
        modifier(NoteScreen(path: path, link: context, camera: camera))
    }
}

private struct NoteScreen: ViewModifier {
    let path: String
    let link: Note.Link?
    let camera: (any NoteScreenshotSource)?

    @Environment(NoteScreens.self) private var screens: NoteScreens?
    @State private var page = UUID()

    private var screen: NoteScreens.Screen { .init(path: path, link: link, camera: camera) }

    func body(content: Content) -> some View {
        content
            .onAppear { screens?.appeared(page, screen) }
            .onChange(of: path) { screens?.changed(page, to: screen) }
            .onChange(of: link) { screens?.changed(page, to: screen) }
            .onDisappear { screens?.disappeared(page) }
    }
}
