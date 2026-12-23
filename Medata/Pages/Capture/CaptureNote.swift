import Estimation
import Training
import UIKit

/// What a note raised from the capture page takes of it (training 10.2, 10.8).
extension CaptureModel: NoteScreenshotSource {
    /// On a refusal, the attempt the estimator refused; or the reason of one made before it ran,
    /// which has no attempt. Nothing while no refusal shows.
    var noteContext: Note.Link? {
        guard case .refused(let refusal, _) = flow.state else { return nil }
        return logEntry.map { Note.Link(attempt: $0.attempt, displayed: nil) } ?? Note.Link(refusal: refusal)
    }

    /// Nothing once the page shows photos: those are in its own hierarchy, as is a source's still.
    func cameraImage() -> UIImage? {
        guard cameraState == .running, frozen.isEmpty else { return nil }
        return (source as? CaptureSession)?.image()
    }
}
