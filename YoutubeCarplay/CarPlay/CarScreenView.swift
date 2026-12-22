import SwiftUI
import UIKit

/// The whole car-screen UI (car screen mode, see CarScreenSceneDelegate). Car screens are small
/// (the VF5 / CarPlay Simulator default is 400 × 240 pt), so everything is compact and large-tap.
struct CarScreenView: View {
    @ObservedObject private var player = PlayerController.shared
    @ObservedObject private var driving = DrivingMonitor.shared
    @State private var showLibrary = true
    @State private var showControls = true
    @State private var hideTask: Task<Void, Never>?

    private var libraryVisible: Bool { showLibrary || player.currentVideo == nil }

    // The layers are separate properties on purpose: with everything inline in `body` the Swift
    // compiler gave up with "Failed to produce diagnostic for expression".
    var body: some View {
        ZStack {
            // Only the black background runs edge to edge: the video and buttons stay inside the
            // safe area so CarPlay's own bars don't cover them.
            Color.black.ignoresSafeArea()
            // Always in the hierarchy so the player is not re-created; PlayerController moves the
            // shared WKWebView in here once a video is picked.
            CarPlayerContainer()
            playerLayer
            libraryLayer
            drivingLayer
        }
        .environment(\.colorScheme, .dark)
        .animation(.easeInOut(duration: 0.2), value: showControls)
        .animation(.easeInOut(duration: 0.2), value: libraryVisible)
        .onChange(of: player.state) { _, _ in playbackStateChanged() }
    }

    /// Our own controls instead of YouTube's (too small for a car screen).
    @ViewBuilder private var playerLayer: some View {
        if !libraryVisible {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { setControls(!showControls) }
            if showControls {
                CarControls(onLibrary: { showLibrary = true })
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder private var libraryLayer: some View {
        if libraryVisible {
            CarLibraryView(onPlay: { video, list in play(video, from: list) }, onClose: closeAction)
                .transition(.move(edge: .bottom))
        }
    }

    @ViewBuilder private var drivingLayer: some View {
        if driving.isMoving { CarDrivingOverlay() }
    }

    /// The library can only be closed when there is a video to go back to.
    private var closeAction: (@MainActor () -> Void)? {
        guard player.currentVideo != nil else { return nil }
        return { closeLibrary() }
    }

    private func play(_ video: Video, from list: [Video]) {
        player.play(video, queue: list)
        showLibrary = false
        setControls(true)
    }

    private func closeLibrary() {
        showLibrary = false
        setControls(true)
    }

    private func playbackStateChanged() {
        if showControls { scheduleHide() }
    }

    private func setControls(_ visible: Bool) {
        showControls = visible
        if visible { scheduleHide() } else { hideTask?.cancel() }
    }

    /// Hides the controls after a few seconds of playback.
    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, PlayerController.shared.isPlaying else { return }
            showControls = false
        }
    }
}

/// Container the shared WKWebView is mounted into on the car screen.
private struct CarPlayerContainer: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        PlayerController.shared.setCarContainer(container)
        return container
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

// MARK: - Player controls

// Note: these subviews are created from other views through their memberwise initializers, so
// they must not have `private` stored properties (that would make the initializer private).
private struct CarControls: View {
    let onLibrary: @MainActor () -> Void
    @ObservedObject var player = PlayerController.shared
    @ObservedObject var store = VideoStore.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                Text(player.currentVideo?.title ?? "")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Spacer(minLength: 12)
                if let video = player.currentVideo {
                    let favorite = store.favorites.contains { $0.id == video.id }
                    CarIconButton(favorite ? "heart.fill" : "heart", size: 18) { store.toggleFavorite(video) }
                        .foregroundStyle(favorite ? Color.pink : Color.white)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 24)
            .background(LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom))

            Spacer()

            VStack(spacing: 6) {
                if player.duration > 0 {
                    HStack(spacing: 8) {
                        Text(Self.format(player.currentTime))
                        ProgressView(value: min(player.currentTime, player.duration), total: player.duration)
                            .tint(.red)
                        Text(Self.format(player.duration))
                    }
                    .font(.caption2.monospacedDigit())
                }
                HStack {
                    CarIconButton("list.bullet", size: 20, action: onLibrary)
                    Spacer()
                    CarIconButton("backward.fill", size: 20) { player.playPrevious() }
                    Spacer()
                    CarIconButton("gobackward.10", size: 20) { player.skip(by: -10) }
                    Spacer()
                    CarIconButton(player.isPlaying ? "pause.fill" : "play.fill", size: 30) { player.togglePlayPause() }
                    Spacer()
                    CarIconButton("goforward.10", size: 20) { player.skip(by: 10) }
                    Spacer()
                    CarIconButton("forward.fill", size: 20) { player.playNext() }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 24)
            .padding(.bottom, 8)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
        }
        .foregroundStyle(.white)
    }

    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct CarIconButton: View {
    let systemName: String
    let size: CGFloat
    let action: @MainActor () -> Void

    init(_ systemName: String, size: CGFloat, action: @escaping @MainActor () -> Void) {
        self.systemName = systemName
        self.size = size
        self.action = action
    }

    var body: some View {
        Button { action() } label: {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 44, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Library

private struct CarLibraryView: View {
    let onPlay: @MainActor (Video, [Video]) -> Void
    let onClose: (@MainActor () -> Void)?

    enum Tab: String, CaseIterable, Identifiable {
        case home = "Trang chủ", search = "Tìm kiếm", favorites = "Yêu thích", history = "Lịch sử"
        var id: String { rawValue }
    }

    @State var tab: Tab = .home
    @ObservedObject var home = HomeFeed.shared
    @ObservedObject var search = SearchModel.shared
    @ObservedObject var store = VideoStore.shared
    @ObservedObject var player = PlayerController.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if let onClose {
                    CarIconButton("xmark", size: 16, action: onClose)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            if tab == .home {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(home.categories) { category in
                            Button(category.title) { home.selectedID = category.id }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(home.selectedID == category.id ? Color.white : Color.white.opacity(0.15),
                                            in: Capsule())
                                .foregroundStyle(home.selectedID == category.id ? Color.black : Color.white)
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .padding(.bottom, 4)
            }

            list
        }
        .background(Color(white: 0.08))
        .foregroundStyle(.white)
        .onAppear {
            home.load()
            if home.selectedID == HomeFeed.forYouID { home.loadForYouIfNeeded() }
        }
    }

    @ViewBuilder private var list: some View {
        switch tab {
        case .home:
            CarVideoList(videos: home.items,
                         emptyText: home.isLoading ? nil : (home.errorMessage ?? "Không có video"),
                         onPlay: onPlay,
                         onRowAppear: { home.loadMoreIfNeeded(after: $0) })
        case .search:
            CarVideoList(videos: search.results,
                         emptyText: search.isLoading ? nil
                            : (search.errorMessage ?? "Tìm kiếm trên iPhone, kết quả sẽ hiện ở đây."),
                         onPlay: onPlay,
                         onRowAppear: { search.loadMoreIfNeeded(after: $0) })
        case .favorites:
            CarVideoList(videos: store.favorites, emptyText: "Chưa có video yêu thích", onPlay: onPlay)
        case .history:
            CarVideoList(videos: store.history, emptyText: "Chưa xem video nào", onPlay: onPlay)
        }
    }
}

private struct CarVideoList: View {
    let videos: [Video]
    /// nil while loading (shows a spinner).
    let emptyText: String?
    let onPlay: @MainActor (Video, [Video]) -> Void
    var onRowAppear: (@MainActor (Video) -> Void)? = nil
    @ObservedObject var player = PlayerController.shared

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(videos) { video in
                    Button { onPlay(video, videos) } label: { row(video) }
                        .buttonStyle(.plain)
                        .onAppear { onRowAppear?(video) }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .overlay {
            if videos.isEmpty {
                if let emptyText {
                    Text(emptyText).font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).padding()
                } else {
                    ProgressView()
                }
            }
        }
    }

    private func row(_ video: Video) -> some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                AsyncImage(url: video.thumbnailURL) { image in
                    image.resizable().aspectRatio(16 / 9, contentMode: .fill)
                } placeholder: {
                    Color.gray.opacity(0.3)
                }
                .frame(width: 96, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                if let duration = video.duration {
                    Text(duration)
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 3)
                        .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
                        .padding(3)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(video.title).font(.footnote.weight(.medium)).lineLimit(2)
                Text(video.subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if video.id == player.currentVideo?.id {
                Image(systemName: "speaker.wave.2.fill").foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

private struct CarDrivingOverlay: View {
    var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 8) {
                Image(systemName: "car.side.fill").font(.largeTitle)
                Text(DrivingMonitor.blockedMessage).multilineTextAlignment(.center).padding(.horizontal)
            }
            .foregroundStyle(.white)
        }
    }
}
