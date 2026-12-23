import RealityKit
import SwiftUI

/// The live camera, drawn by RealityKit from the capture's own session (14.1). In the hierarchy
/// only while that session runs, so nothing renders the camera in a scene that is not in the
/// foreground (1.9).
struct CameraPreview: View {
    let camera: CaptureSession

    var body: some View {
        RealityView { content in
            await camera.attachToRealityView()
            content.camera = .spatialTracking
            // Effects for virtual content, of which there is none.
            content.renderingEffects.motionBlur = .disabled
            content.renderingEffects.depthOfField = .disabled
            content.renderingEffects.cameraGrain = .disabled
        }
    }
}
