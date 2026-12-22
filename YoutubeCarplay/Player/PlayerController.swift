import AVFoundation
import Combine
import MediaPlayer
import UIKit
import WebKit

/// Owns the single WKWebView that plays YouTube via the IFrame Player API.
/// The phone UI shows this web view; CarPlay templates and lock-screen/steering-wheel
/// buttons drive it through this controller. The video reaches the car display through
/// AirPlay video (CarPlay "video in car"), which WebKit supports for <video> elements.
@MainActor
final class PlayerController: NSObject, ObservableObject {
    static let shared = PlayerController()

    enum State: Int {
        case unstarted = -1, ended = 0, playing = 1, paused = 2, buffering = 3, cued = 5
    }

    @Published private(set) var currentVideo: Video?
    @Published private(set) var state: State = .unstarted
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isReady = false
    /// True while the <video> element plays on an AirPlay target (e.g. the car display).
    @Published private(set) var isExternalPlayback = false
    @Published var lastError: String?
    /// True while the video is drawn on the CarPlay screen (window mode, see CarPlaySceneDelegate).
    @Published private(set) var isOnCarScreen = false

    /// Up-next list taken from the list the user picked a video from.
    private(set) var queue: [Video] = []
    private var reloadAfterCrash = false

    let webView: WKWebView
    private weak var phoneContainer: UIView?
    private weak var carContainer: UIView?

    var isPlaying: Bool { state == .playing || state == .buffering }

    private override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // Lets the full-screen button inside the YouTube player open the native full-screen video view.
        config.preferences.isElementFullscreenEnabled = true

        let controller = config.userContentController
        controller.addUserScript(WKUserScript(source: PlayerHTML.airPlayBridgeScript,
                                              injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: false))

        webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never

        super.init()

        controller.add(WeakScriptHandler(self), name: "player")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.loadHTMLString(PlayerHTML.page, baseURL: URL(string: PlayerHTML.origin))

        configureAudioSession()
        configureRemoteCommands()
        observeRouteChanges()
    }

    // MARK: - Where the video is drawn

    /// The phone's player area registers itself here.
    func setPhoneContainer(_ view: UIView) {
        phoneContainer = view
        mountWebView()
    }

    /// CarPlay window mode: pass the car window's view to move the video onto the car screen,
    /// or nil when CarPlay disconnects to bring it back to the phone.
    func setCarContainer(_ view: UIView?) {
        carContainer = view
        mountWebView()
    }

    /// Debug switch (phone UI ▸ ⋯ menu): keep the WKWebView on the phone even when the CarPlay
    /// window is connected, to check whether web content is what makes CarPlay drop the app.
    static let keepVideoOnPhoneKey = "debug.keepVideoOnPhone"
    static var keepVideoOnPhone: Bool { UserDefaults.standard.bool(forKey: keepVideoOnPhoneKey) }

    /// Re-applies where the web view should live (after toggling the debug switch).
    func remountWebView() { mountWebView() }

    /// There is only one WKWebView (one YouTube player), so it is moved, not duplicated:
    /// playback continues while it changes screens.
    private func mountWebView() {
        // Only move to the car once a video is picked: the car screen shows the plain UIKit idle
        // screen until then (and this tells apart "web view on CarPlay" problems from others).
        let car = (Self.keepVideoOnPhone || currentVideo == nil) ? nil : carContainer
        let onCar = car != nil
        if isOnCarScreen != onCar { isOnCarScreen = onCar }
        guard let target = car ?? phoneContainer, webView.superview !== target else { return }
        print("[CarPlay] mount web view on \(onCar ? "car" : "phone"), size \(target.bounds.size)")
        webView.removeFromSuperview()
        webView.frame = target.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        target.insertSubview(webView, at: 0)   // overlays (driving warning…) stay on top
    }

    // MARK: - Commands

    func play(_ video: Video, queue: [Video] = []) {
        guard DrivingMonitor.shared.allowsVideo else {
            lastError = DrivingMonitor.blockedMessage
            return
        }
        self.queue = queue.isEmpty ? [video] : queue
        currentVideo = video
        mountWebView()
        currentTime = 0
        duration = 0
        try? AVAudioSession.sharedInstance().setActive(true)
        call("ytLoad(\(jsString(video.id)))")
        VideoStore.shared.recordPlayed(video)
        updateNowPlaying()
    }

    func resume() {
        guard DrivingMonitor.shared.allowsVideo else {
            lastError = DrivingMonitor.blockedMessage
            return
        }
        call("ytPlay()")
    }

    func pause() { call("ytPause()") }

    func togglePlayPause() { isPlaying ? pause() : resume() }

    func seek(to seconds: Double) {
        call("ytSeek(\(max(0, seconds)))")
        currentTime = seconds
        updateNowPlaying()
    }

    func skip(by delta: Double) { seek(to: currentTime + delta) }

    func playNext() { step(+1) }
    func playPrevious() {
        if currentTime > 5 { seek(to: 0) } else { step(-1) }
    }

    private func step(_ offset: Int) {
        guard let current = currentVideo,
              let index = queue.firstIndex(where: { $0.id == current.id }) else { return }
        let target = index + offset
        if queue.indices.contains(target) {
            play(queue[target], queue: queue)
        } else if offset > 0 {
            autoplayRelated(after: current)
        }
    }

    /// End of the list: continue with a related video, like YouTube's autoplay.
    private func autoplayRelated(after video: Video) {
        Task {
            let played = Set(VideoStore.shared.history.prefix(50).map(\.id)).union(queue.map(\.id))
            guard let related = try? await InnerTubeClient.shared.related(to: video.id),
                  currentVideo?.id == video.id else { return }
            let fresh = related.filter { !played.contains($0.id) }
            guard let next = fresh.first else { return }
            play(next, queue: queue + [next] + fresh.dropFirst())
        }
    }

    private func call(_ js: String) {
        webView.evaluateJavaScript(js) { _, error in
            if let error { print("[Player] JS error for \(js): \(error)") }
        }
    }

    private func jsString(_ s: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [s])
        let array = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(array.dropFirst().dropLast())   // ["abc"] -> "abc" with quotes
    }

    // MARK: - Messages from JS

    fileprivate func handle(event: String, data: Any?) {
        switch event {
        case "ready":
            isReady = true
            if reloadAfterCrash, let video = currentVideo {
                reloadAfterCrash = false
                call("ytLoad(\(jsString(video.id)))")
                if currentTime > 0 { call("ytSeek(\(currentTime))") }
            }
        case "state":
            if let raw = data as? Int, let newState = State(rawValue: raw) {
                state = newState
                if newState == .ended { playNext() }
                updateNowPlaying()
            }
        case "time":
            if let dict = data as? [String: Any] {
                currentTime = (dict["current"] as? Double) ?? currentTime
                duration = (dict["duration"] as? Double) ?? duration
            }
        case "meta":
            if let dict = data as? [String: Any],
               let id = dict["id"] as? String, id == currentVideo?.id {
                let title = (dict["title"] as? String) ?? ""
                let author = (dict["author"] as? String) ?? ""
                if !title.isEmpty {
                    currentVideo?.title = title
                    currentVideo?.channel = author
                    VideoStore.shared.updateMetadata(id: id, title: title, channel: author)
                    updateNowPlaying()
                }
            }
        case "airplay":
            isExternalPlayback = (data as? Bool) ?? false
        case "error":
            let code = (data as? Int) ?? -1
            lastError = Self.describe(errorCode: code)
            // Video can't be embedded / is unavailable: move on.
            if code == 100 || code == 101 || code == 150 { playNext() }
        default:
            break
        }
    }

    private static func describe(errorCode: Int) -> String {
        switch errorCode {
        case 2: return "ID video không hợp lệ."
        case 5: return "Lỗi trình phát HTML5."
        case 100: return "Video không tồn tại hoặc đã bị xoá."
        case 101, 150: return "Chủ sở hữu không cho phép phát video này bên ngoài YouTube."
        case 152, 153: return "Lỗi cấu hình trình phát (thiếu origin/referrer)."
        default: return "Lỗi trình phát YouTube (\(errorCode))."
        }
    }

    // MARK: - Audio session, AirPlay route, Now Playing

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        // .longFormVideo makes the system offer video-capable AirPlay routes (car display, Apple TV).
        try? session.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
    }

    private func observeRouteChanges() {
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Fallback signal if the injected script cannot see the <video> element.
                if AVAudioSession.isAirPlayRouteActive { self.isExternalPlayback = true }
            }
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in self?.resume(); return .success }
        center.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in self?.togglePlayPause(); return .success }
        center.nextTrackCommand.addTarget { [weak self] _ in self?.playNext(); return .success }
        center.previousTrackCommand.addTarget { [weak self] _ in self?.playPrevious(); return .success }
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.addTarget { [weak self] _ in self?.skip(by: 15); return .success }
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.addTarget { [weak self] _ in self?.skip(by: -15); return .success }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: event.positionTime)
            return .success
        }
    }

    /// Note: WebKit may also publish its own Now Playing info for the web view's media;
    /// whichever is written last wins. We re-publish on every state change.
    private func updateNowPlaying() {
        guard let video = currentVideo else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: video.title,
            MPMediaItemPropertyArtist: video.channel,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        ThumbnailLoader.shared.image(for: video) { image in
            guard let image, self.currentVideo?.id == video.id else { return }
            var updated = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? info
            updated[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = updated
        }
    }
}

// MARK: - WKNavigationDelegate

extension PlayerController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        print("[Player] player page loaded")
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        print("[Player] player page failed: \(error)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        print("[Player] web content process terminated, reloading")
        isReady = false
        reloadAfterCrash = true
        webView.loadHTMLString(PlayerHTML.page, baseURL: URL(string: PlayerHTML.origin))
    }
}

// MARK: - WKUIDelegate

extension PlayerController: WKUIDelegate {
    /// Links that want a new window ("Watch on YouTube", channel name…) open in the YouTube app / Safari.
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { UIApplication.shared.open(url) }
        return nil
    }
}

// MARK: - Helpers

/// Avoids the retain cycle WKUserContentController creates with its message handlers.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: PlayerController?
    init(_ target: PlayerController) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let event = body["event"] as? String else { return }
        let data = body["data"]
        MainActor.assumeIsolated {
            target?.handle(event: event, data: data is NSNull ? nil : data)
        }
    }
}

extension AVAudioSession {
    static var isAirPlayRouteActive: Bool {
        sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }
}
