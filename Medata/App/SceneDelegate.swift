import MedataKit
import UIKit

/// Names `SceneDelegate` for every scene, so the app-icon quick actions reach it.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

/// Maps a chosen quick action to its destination (platform 7.1, 7.2).
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    /// The app's one router, set by `MedataApp.init` before any scene connects.
    static var router: AppRouter?

    /// Cold start: the chosen item comes with the connection.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        if let item = options.shortcutItem { open(item) }
    }

    /// Warm start.
    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem
    ) async -> Bool {
        open(shortcutItem)
    }

    /// The item's type is a `Launcher`'s raw value, as in the Info.plist. An unknown item opens nothing.
    @discardableResult
    private func open(_ item: UIApplicationShortcutItem) -> Bool {
        guard let launcher = Launcher(rawValue: item.type), let router = Self.router else { return false }
        router.open(launcher.destination)
        return true
    }
}
