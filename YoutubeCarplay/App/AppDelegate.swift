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
        // "Phone" -> PhoneSceneDelegate, "CarScreen" -> CarScreenSceneDelegate (APTV-style plain
        // window on the car screen), "CarPlay" -> CarPlaySceneDelegate (template / map window).
        let role = connectingSceneSession.role
        if role == carScreenSceneRole {
            let config = UISceneConfiguration(name: "CarScreen", sessionRole: role)
            config.sceneClass = UIWindowScene.self
            config.delegateClass = CarScreenSceneDelegate.self
            return config
        }
        return UISceneConfiguration(name: role == .carTemplateApplication ? "CarPlay" : "Phone", sessionRole: role)
    }
}
