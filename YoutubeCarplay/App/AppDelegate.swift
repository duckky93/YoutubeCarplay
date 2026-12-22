import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        print("[CarPlay] scene connecting, role=\(connectingSceneSession.role.rawValue)")
        // Scene classes are declared in Info.plist (UIApplicationSceneManifest):
        // "Phone" -> PhoneSceneDelegate, "CarPlay" -> CarPlaySceneDelegate.
        return UISceneConfiguration(name: connectingSceneSession.role == .carTemplateApplication ? "CarPlay" : "Phone",
                                    sessionRole: connectingSceneSession.role)
    }
}
