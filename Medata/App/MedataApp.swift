import AppIntents
import Navigation
import SwiftUI

@main
struct MedataApp: App {
    @State private var router: AppRouter

    init() {
        // The one router, shared by views and intents.
        let router = AppRouter()
        AppDependencyManager.shared.add(dependency: router)
        _router = State(initialValue: router)
    }

    var body: some Scene {
        WindowGroup {
            RootTabs()
                .environment(router)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    // A link only names a destination; unknown links are dropped.
                    if let destination = Destination(url: url) { router.open(destination) }
                }
        }
    }
}
