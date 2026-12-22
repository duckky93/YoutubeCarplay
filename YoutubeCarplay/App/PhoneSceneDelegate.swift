import AVFoundation
import SwiftUI
import UIKit

final class PhoneSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UIHostingController(rootView: ContentView())
        window.makeKeyAndVisible()
        self.window = window

        DrivingMonitor.shared.start()

        // Deep link on cold start: youtubecarplay://play?v=ID (or a shared youtube URL).
        if let url = connectionOptions.urlContexts.first?.url { open(url) }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        if let url = URLContexts.first?.url { open(url) }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        // YouTube's terms don't allow background play. Only keep playing while the video itself is
        // on the car screen: in the CarPlay window, or on an external AirPlay display.
        let player = PlayerController.shared
        let onCar = player.isOnCarScreen || player.isExternalPlayback || AVAudioSession.isAirPlayRouteActive
        if player.isPlaying && !onCar {
            player.pause()
        }
    }

    private func open(_ url: URL) {
        let v = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "v" })?.value
        let id = v.flatMap { Video.isValidID($0) ? $0 : nil } ?? Video.extractID(from: url.absoluteString)
        guard let id else { return }
        Task { @MainActor in
            PlayerController.shared.play(Video(id: id, title: "YouTube", channel: ""))
        }
    }
}
