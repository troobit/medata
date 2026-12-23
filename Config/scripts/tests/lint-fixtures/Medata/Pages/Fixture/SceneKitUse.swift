// Fails deprecated_scenekit once on each line marked `expect`. A comment that names SceneKit's
// ARSCNView and SCNView, or `import SceneKit`, is not flagged.
import SceneKit // expect
import SwiftUI

struct SceneKitUse {
    let camera: ARSCNView // expect
    let scene = SCNView() // expect
    let words = "import SceneKit, ARSCNView and SCNView"
}
