import CarPlay
import Combine
import UIKit

/// CarPlay UI, in one of two modes depending on the app's CarPlay entitlement:
///
/// - **Window mode** (`com.apple.developer.carplay-maps`, like CarTube): CarPlay gives navigation
///   apps a `CPWindow` they can draw into. The YouTube WKWebView is moved into that window, so the
///   video plays full screen on the car display. A `CPMapTemplate` on top provides the buttons
///   (list, previous, play/pause, next). Apple only grants this entitlement to real navigation
///   apps, so this mode runs in the Xcode CarPlay Simulator and on sideloaded builds (TrollStore).
///
/// - **Template mode** (`com.apple.developer.carplay-video`, the official way): only Apple's
///   templates (tabs, lists, Now Playing); the video reaches the car display via AirPlay video on
///   cars that support "video in car".
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private var carWindow: CPWindow?
    private var mapTemplate: CPMapTemplate?
    private var cancellables = Set<AnyCancellable>()

    private lazy var homeTemplate = makeListTemplate(title: "Trang chủ", systemImage: "house.fill")
    private lazy var favoritesTemplate = makeListTemplate(title: "Yêu thích", systemImage: "heart.fill")
    private lazy var historyTemplate = makeListTemplate(title: "Lịch sử", systemImage: "clock.fill")

    private var isWindowMode: Bool { carWindow != nil }

    // Window-mode controls.
    private lazy var playPauseButton = makeMapButton("play.fill") { PlayerController.shared.togglePlayPause() }
    private lazy var favoriteBarButton = CPBarButton(title: "♡ Thích") { _ in
        if let video = PlayerController.shared.currentVideo { VideoStore.shared.toggleFavorite(video) }
    }

    // MARK: Scene lifecycle – window mode (carplay-maps)

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController,
                                  to window: CPWindow) {
        connectedAt = Date()
        log("didConnect (window mode) window=\(window.bounds.size) scale=\(window.screen.scale)")
        self.interfaceController = interfaceController
        self.carWindow = window

        let videoController = CarVideoViewController()
        window.rootViewController = videoController
        videoController.loadViewIfNeeded()
        log("rootViewController set")
        PlayerController.shared.setCarContainer(videoController.view)
        log("web view moved to car window")

        let map = makeMapTemplate()
        mapTemplate = map
        interfaceController.setRootTemplate(map, animated: false) { [weak self] ok, error in
            self?.log("setRootTemplate(CPMapTemplate) ok=\(ok) error=\(String(describing: error))")
            // Nothing playing yet: open the "Trang chủ" list straight away instead of a black screen.
            if ok, PlayerController.shared.currentVideo == nil { self?.showLibrary(openHome: true) }
        }
        commonSetup()
        bindWindowControls()
        log("window mode ready")
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnect interfaceController: CPInterfaceController,
                                  from window: CPWindow) {
        log("didDisconnect (window mode)")
        PlayerController.shared.setCarContainer(nil)
        window.rootViewController = nil
        mapTemplate = nil
        teardown()
    }

    // MARK: Scene lifecycle – template mode (carplay-video / carplay-audio)

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        log("didConnect (template callback)")
        // A navigation app gets the `to window:` callback instead; wait one run-loop turn so we
        // never build the template UI on top of the window UI.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.carWindow == nil else { return }
            self.log("template mode")
            self.interfaceController = interfaceController
            let tabs = CPTabBarTemplate(templates: [self.homeTemplate, self.favoritesTemplate, self.historyTemplate])
            interfaceController.setRootTemplate(tabs, animated: false) { [weak self] ok, error in
                self?.log("setRootTemplate(CPTabBarTemplate) ok=\(ok) error=\(String(describing: error))")
            }
            self.configureNowPlaying()
            self.commonSetup()
        }
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        log("didDisconnect (template callback)")
        if !isWindowMode { teardown() }
    }

    /// Filter the Xcode console with "[CarPlay]" to follow the connection steps.
    private func log(_ message: String) {
        let elapsed = connectedAt.map { String(format: " +%.1fs", Date().timeIntervalSince($0)) } ?? ""
        print("[CarPlay]\(elapsed) \(message)")
    }
    private var connectedAt: Date?

    private func commonSetup() {
        bindData()
        HomeFeed.shared.loadForYouIfNeeded()
        DrivingMonitor.shared.start()
    }

    private func teardown() {
        cancellables.removeAll()
        interfaceController = nil
        carWindow = nil
    }

    // MARK: Window mode UI

    private func makeMapTemplate() -> CPMapTemplate {
        let map = CPMapTemplate()
        // While a video plays, the buttons fade out after a few seconds so the video is truly full
        // screen; touching the screen (or the car's knob) brings them back. While idle they stay.
        map.automaticallyHidesNavigationBar = false
        map.hidesButtonsWithNavigationBar = true
        map.leadingNavigationBarButtons = [CPBarButton(title: "☰ Danh sách") { [weak self] _ in self?.showLibrary() }]
        map.trailingNavigationBarButtons = [favoriteBarButton]
        map.mapButtons = [
            makeMapButton("gobackward.10") { PlayerController.shared.skip(by: -10) },
            makeMapButton("backward.fill") { PlayerController.shared.playPrevious() },
            playPauseButton,
            makeMapButton("forward.fill") { PlayerController.shared.playNext() },
        ]
        return map
    }

    private func makeMapButton(_ symbol: String, action: @escaping @MainActor () -> Void) -> CPMapButton {
        let button = CPMapButton { _ in MainActor.assumeIsolated { action() } }
        button.image = UIImage(systemName: symbol)
        return button
    }

    private func bindWindowControls() {
        let player = PlayerController.shared
        player.$state
            .map { $0 == .playing || $0 == .buffering }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] playing in
                self?.playPauseButton.image = UIImage(systemName: playing ? "pause.fill" : "play.fill")
                self?.mapTemplate?.automaticallyHidesNavigationBar = playing
            }
            .store(in: &cancellables)

        player.$currentVideo
            .combineLatest(VideoStore.shared.$favorites)
            .receive(on: RunLoop.main)
            .sink { [weak self] video, _ in
                let liked = video.map { VideoStore.shared.isFavorite($0) } ?? false
                self?.favoriteBarButton.title = liked ? "♥ Đã thích" : "♡ Thích"
            }
            .store(in: &cancellables)
    }

    /// Navigation apps can't use a tab bar, so the library is a grid menu that opens the lists.
    private func showLibrary(openHome: Bool = false) {
        guard let interfaceController else { return }
        let entries: [(String, String, CPListTemplate)] = [
            ("Trang chủ", "house.fill", homeTemplate),
            ("Yêu thích", "heart.fill", favoritesTemplate),
            ("Lịch sử", "clock.fill", historyTemplate),
        ]
        let buttons = entries.map { title, symbol, list in
            CPGridButton(titleVariants: [title], image: UIImage(systemName: symbol)!) { [weak interfaceController] _ in
                interfaceController?.pushTemplate(list, animated: true, completion: nil)
            }
        }
        interfaceController.pushTemplate(CPGridTemplate(title: "Danh sách", gridButtons: buttons),
                                         animated: !openHome) { [weak self] _, _ in
            if openHome, let home = self?.homeTemplate {
                interfaceController.pushTemplate(home, animated: false, completion: nil)
            }
        }
    }

    // MARK: Lists (both modes)

    private func makeListTemplate(title: String, systemImage: String) -> CPListTemplate {
        let template = CPListTemplate(title: title, sections: [])
        template.tabTitle = title
        template.tabImage = UIImage(systemName: systemImage)
        template.emptyViewTitleVariants = ["Chưa có video"]
        template.emptyViewSubtitleVariants = ["Tìm và xem video trên iPhone"]
        return template
    }

    private func bindData() {
        let store = VideoStore.shared
        let player = PlayerController.shared

        // "Dành cho bạn" feed (related to watch history), same as the phone's home screen.
        HomeFeed.shared.$feeds
            .map { $0[HomeFeed.forYouID] ?? [] }
            .removeDuplicates()
            .combineLatest(player.$currentVideo.map { $0?.id }.removeDuplicates())
            .receive(on: RunLoop.main)
            .sink { [weak self] videos, playingID in
                guard let self else { return }
                self.homeTemplate.updateSections([self.section(for: videos, playingID: playingID)])
            }
            .store(in: &cancellables)

        store.$favorites
            .combineLatest(player.$currentVideo.map { $0?.id }.removeDuplicates())
            .receive(on: RunLoop.main)
            .sink { [weak self] videos, playingID in
                guard let self else { return }
                self.favoritesTemplate.updateSections([self.section(for: videos, playingID: playingID)])
            }
            .store(in: &cancellables)

        store.$history
            .combineLatest(player.$currentVideo.map { $0?.id }.removeDuplicates())
            .receive(on: RunLoop.main)
            .sink { [weak self] videos, playingID in
                guard let self else { return }
                self.historyTemplate.updateSections([self.section(for: videos, playingID: playingID)])
            }
            .store(in: &cancellables)

        player.$lastError
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] message in self?.showAlert(message) }
            .store(in: &cancellables)
    }

    private func section(for videos: [Video], playingID: String?) -> CPListSection {
        let limited = Array(videos.prefix(CPListTemplate.maximumItemCount))
        let items: [CPListItem] = limited.map { video in
            let item = CPListItem(text: video.title, detailText: video.subtitle)
            item.isPlaying = (video.id == playingID)
            item.playingIndicatorLocation = .trailing
            item.handler = { [weak self] _, completion in
                self?.select(video, in: limited)
                completion()
            }
            ThumbnailLoader.shared.image(for: video) { image in
                if let image { item.setImage(image) }
            }
            return item
        }
        return CPListSection(items: items)
    }

    private func select(_ video: Video, in list: [Video]) {
        guard DrivingMonitor.shared.allowsVideo else {
            showAlert(DrivingMonitor.blockedMessage)
            return
        }
        PlayerController.shared.play(video, queue: list)
        if isWindowMode {
            // Back to the full-screen video.
            interfaceController?.popToRootTemplate(animated: true, completion: nil)
        } else {
            showNowPlaying()
        }
    }

    // MARK: Now Playing (template mode only; not available to navigation apps)

    private func configureNowPlaying() {
        let nowPlaying = CPNowPlayingTemplate.shared
        let favorite = CPNowPlayingImageButton(image: UIImage(systemName: "heart")!) { _ in
            if let video = PlayerController.shared.currentVideo {
                VideoStore.shared.toggleFavorite(video)
            }
        }
        nowPlaying.updateNowPlayingButtons([favorite])
        nowPlaying.isUpNextButtonEnabled = false
        nowPlaying.isAlbumArtistButtonEnabled = false
    }

    private func showNowPlaying() {
        guard let interfaceController else { return }
        let nowPlaying = CPNowPlayingTemplate.shared
        if interfaceController.templates.contains(where: { $0 === nowPlaying }) { return }
        interfaceController.pushTemplate(nowPlaying, animated: true, completion: nil)
    }

    private func showAlert(_ message: String) {
        guard let interfaceController, interfaceController.presentedTemplate == nil else { return }
        let ok = CPAlertAction(title: "OK", style: .cancel) { [weak interfaceController] _ in
            interfaceController?.dismissTemplate(animated: true, completion: nil)
        }
        let alert = CPAlertTemplate(titleVariants: [message], actions: [ok])
        interfaceController.presentTemplate(alert, animated: true, completion: nil)
    }
}
