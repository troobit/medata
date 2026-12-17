import AppIntents
import MedataKit
import SwiftUI

@main
struct MedataApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var router: AppRouter
    @State private var developerMode: DeveloperMode
    /// Nil when the database could not be opened; nothing is written in that case.
    private let storage: Storage?
    private let artefacts: ArtefactStore

    /// Runs for every launch, including background launches that never show a scene.
    init() {
        // The one router, shared by views, intents and quick actions.
        let router = AppRouter()
        AppDependencyManager.shared.add(dependency: router)
        _router = State(initialValue: router)
        SceneDelegate.router = router

        let directory = Self.directory
        storage = try? Storage(directory: directory, schema: moduleSchemas)
        artefacts = ArtefactStore(directory: directory)
        #if DEBUG
        // A UI test starts from the defaults of a first launch.
        if UserDefaults.standard.bool(forKey: "freshDefaults"), let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
        #endif
        let developerMode = DeveloperMode()
        _developerMode = State(initialValue: developerMode)

        Log(category: "app").launch(modelSource: Self.modelSource, developerMode: developerMode.isOn)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if storage == nil {
                    Text("Medata's data could not be opened.")
                } else {
                    RootTabs()
                        .environment(router)
                        .environment(developerMode)
                        .onOpenURL { url in
                            // A link only names a destination; unknown links are dropped.
                            if let destination = Destination(url: url) { router.open(destination) }
                        }
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    private static var directory: URL {
        #if DEBUG
        // A UI test names a directory that cannot be created, to see the screen for a database that did not open.
        if let path = UserDefaults.standard.string(forKey: "storageDirectory") { return URL(filePath: path) }
        #endif
        return URL.applicationSupportDirectory.appending(path: "Medata")
    }

    #if MODEL_STUB
    private static let modelSource = ModelSource.stub
    #else
    private static let modelSource = ModelSource.model
    #endif
}
