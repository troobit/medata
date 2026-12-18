import Launchers
import Navigation
import UIKit

/// Names `SceneDelegate` as the scene's delegate, so the app-icon quick actions reach it.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

/// Opens the destination of the app-icon quick action the user chose (platform 7.1, 7.2): from the
/// connection options at a cold start, and from `performActionFor` with the app running. The
/// action's type is a `Launcher`'s raw value.
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let item = connectionOptions.shortcutItem {
            open(item)
        }
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem) async -> Bool {
        open(shortcutItem)
    }

    @discardableResult
    private func open(_ item: UIApplicationShortcutItem) -> Bool {
        guard let launcher = Launcher(rawValue: item.type) else { return false }
        MedataApp.router.open(launcher.destination)
        return true
    }
}
