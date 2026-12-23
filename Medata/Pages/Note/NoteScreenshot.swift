import UIKit

/// The picture a note keeps of the screen it was raised from (training 10.2).
enum NoteScreenshot {
    /// The window as it stands, with the camera's image beneath it. Nothing where the window could not be drawn.
    static func take(of window: UIView, camera: UIImage?) -> UIImage? {
        let format = UIGraphicsImageRendererFormat(for: window.traitCollection)
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        var isWhole = false
        let hierarchy = renderer.image { _ in isWhole = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
        // With a camera on screen the picture is not whole: the camera is what it lacks.
        guard let camera else { return isWhole ? hierarchy : nil }
        return renderer.image { _ in
            camera.draw(in: filling(window.bounds, with: camera.size))
            // The page's ground beneath its camera is black, so the lighter of the two is what shows.
            hierarchy.draw(in: window.bounds, blendMode: .lighten, alpha: 1)
        }
    }

    /// Where an image lies that covers the bounds, as the camera's preview does.
    private static func filling(_ bounds: CGRect, with size: CGSize) -> CGRect {
        let scale = max(bounds.width / size.width, bounds.height / size.height)
        let filled = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(origin: CGPoint(x: bounds.midX - filled.width / 2, y: bounds.midY - filled.height / 2), size: filled)
    }
}
