import AppIntents
import Navigation
import SwiftUI

@main
struct MedataApp: App {
    /// The one router, shared by the views (environment) and the launcher intents (dependency).
    private let router = AppRouter()

    init() {
        let router = router
        AppDependencyManager.shared.add(dependency: router)
    }

    var body: some Scene {
        WindowGroup {
            RootTabs()
                .environment(router)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    // A link only opens its destination; it writes nothing (6.9). Unknown links are dropped.
                    if let destination = Destination(url: url) {
                        router.open(destination)
                    }
                }
        }
    }
}
