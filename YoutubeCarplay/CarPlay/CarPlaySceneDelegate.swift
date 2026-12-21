import CarPlay
import Combine
import UIKit

/// CarPlay UI. Third-party apps cannot draw arbitrary views (e.g. a WKWebView) on the CarPlay
/// screen; they can only use Apple's templates. So the car screen is used for *browsing and
/// control* (lists + Now Playing), while the *video* itself reaches the car display through
/// AirPlay video from the WKWebView running on the iPhone (CarPlay "video in car", parked only).
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private var cancellables = Set<AnyCancellable>()

    private lazy var homeTemplate = makeListTemplate(title: "Trang chủ", systemImage: "house.fill")
    private lazy var favoritesTemplate = makeListTemplate(title: "Yêu thích", systemImage: "heart.fill")
    private lazy var historyTemplate = makeListTemplate(title: "Lịch sử", systemImage: "clock.fill")

    // MARK: Scene lifecycle

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController

        let tabs = CPTabBarTemplate(templates: [homeTemplate, favoritesTemplate, historyTemplate])
        interfaceController.setRootTemplate(tabs, animated: false, completion: nil)

        configureNowPlaying()
        bindData()
        HomeFeed.shared.loadForYouIfNeeded()
        DrivingMonitor.shared.start()
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        cancellables.removeAll()
        self.interfaceController = nil
    }

    // MARK: Templates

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
            let item = CPListItem(text: video.title, detailText: video.channel)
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
        showNowPlaying()
    }

    // MARK: Now Playing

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
