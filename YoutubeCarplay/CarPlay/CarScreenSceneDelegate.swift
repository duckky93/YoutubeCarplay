import SwiftUI
import UIKit

/// UIKit has no Swift constant for this role (there is no `UISceneSession.Role.carPlay`).
let carScreenSceneRole = UISceneSession.Role(rawValue: "UIWindowSceneSessionRoleCarPlay")

/// "Car screen" mode, the way APTV shows a browser on CarPlay (iOS 26.4+, CarPlay video + audio
/// entitlements): CarPlay gives the app an ordinary `UIWindowScene` instead of a template scene,
/// so the app draws its own UI there, including the YouTube WKWebView, and gets the car's touches.
final class CarScreenSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var connectedAt = Date()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        connectedAt = Date()
        guard let windowScene = scene as? UIWindowScene else {
            log("willConnect: not a UIWindowScene (\(type(of: scene)))")
            return
        }
        log("willConnect role=\(session.role.rawValue) size=\(windowScene.coordinateSpace.bounds.size) "
            + "scale=\(windowScene.screen.scale)")

        let host = UIHostingController(rootView: CarScreenView())
        host.view.backgroundColor = .black
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        log("window visible")
        // Once laid out: which edges CarPlay's own bars cover.
        DispatchQueue.main.async { [weak self] in
            self?.log("window=\(window.bounds.size) safeAreaInsets=\(window.safeAreaInsets)")
        }
    }

    func sceneDidBecomeActive(_ scene: UIScene) { log("active") }
    func sceneWillResignActive(_ scene: UIScene) { log("will resign active") }

    func sceneDidDisconnect(_ scene: UIScene) {
        log("disconnected")
        PlayerController.shared.setCarContainer(nil)
        window = nil
    }

    private func log(_ message: String) {
        print(String(format: "[CarScreen] +%.1fs ", Date().timeIntervalSince(connectedAt)) + message)
    }
}
