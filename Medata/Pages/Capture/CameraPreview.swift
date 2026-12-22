import ARKit
import SwiftUI
import UIKit

/// The live camera, full-bleed (14.1): ARKit's own view drawing the session on a phone, and the
/// stored photo from `FixedFrameSource` on the simulator.
struct CameraPreview: View {
    let source: any FrameSource

    var body: some View {
        if let session = source as? CaptureSession {
            ARPreview(session: session.session)
        } else {
            #if DEBUG
            if source is FixedFrameSource, let image = UIImage(data: FixedFrameSource.photo) {
                FilledImage(image: image)
            }
            #endif
        }
    }
}

/// ARKit's view of a session it does not run: the page starts and pauses it.
private struct ARPreview: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.session = session
        view.automaticallyUpdatesLighting = false
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {}
}
