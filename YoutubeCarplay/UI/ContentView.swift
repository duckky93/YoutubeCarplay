import AVKit
import SwiftUI
import WebKit

struct ContentView: View {
    @ObservedObject private var player = PlayerController.shared
    @ObservedObject private var store = VideoStore.shared
    @ObservedObject private var driving = DrivingMonitor.shared
    @ObservedObject private var home = HomeFeed.shared
    @ObservedObject private var search = SearchModel.shared

    private enum Tab: String, CaseIterable { case home = "Trang chủ", favorites = "Yêu thích", history = "Lịch sử" }

    @State private var tab: Tab = .home
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            playerSection
            VStack(spacing: 8) {
                searchBar
                if !(searchFocused && !search.suggestions.isEmpty) {
                    Picker("", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            content
        }
        .onAppear { home.load() }
        .alert("Thông báo", isPresented: Binding(
            get: { player.lastError != nil },
            set: { if !$0 { player.lastError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(player.lastError ?? "")
        }
    }

    // MARK: Player

    /// A single PlayerWebView stays in the hierarchy at all times (moving the WKWebView between
    /// views would interrupt playback); it is collapsed until something is playing.
    private var playerSection: some View {
        let hasVideo = player.currentVideo != nil
        return VStack(spacing: 0) {
            ZStack {
                PlayerWebView(webView: player.webView)
                if driving.isMoving { DrivingOverlay() }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .frame(maxHeight: hasVideo ? .infinity : 0)
            .clipped()
            .background(Color.black)

            if hasVideo {
                controls
                Divider()
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 20) {
            Button { player.playPrevious() } label: { Image(systemName: "backward.fill") }
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2)
            }
            Button { player.playNext() } label: { Image(systemName: "forward.fill") }

            if let video = player.currentVideo {
                Button { store.toggleFavorite(video) } label: {
                    Image(systemName: store.isFavorite(video) ? "heart.fill" : "heart")
                }
                Text(video.title).font(.caption).lineLimit(1)
            }

            Spacer(minLength: 0)

            if player.isExternalPlayback {
                Image(systemName: "car.fill").foregroundStyle(.green)
            }
            AirPlayButton().frame(width: 32, height: 32)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    // MARK: Search bar

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Tìm kiếm trên YouTube", text: $search.query)
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit {
                    search.submit()
                    tab = .home
                }
            if search.isLoading {
                ProgressView()
            } else if !search.query.isEmpty || search.isShowingResults {
                Button {
                    search.clear()
                    searchFocused = false
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground), in: Capsule())
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if searchFocused && !search.suggestions.isEmpty {
            suggestionList
        } else {
            switch tab {
            case .home:
                if search.isShowingResults {
                    VideoList(videos: search.results,
                              emptyText: search.isLoading ? nil : (search.errorMessage ?? "Không có kết quả"),
                              onPlay: { player.play($0, queue: search.results) },
                              onAppearLast: { search.loadMoreIfNeeded(after: $0) })
                } else {
                    homeFeed
                }
            case .favorites:
                VideoList(videos: store.favorites, emptyText: "Chưa có video yêu thích",
                          onPlay: { player.play($0, queue: store.favorites) })
            case .history:
                VideoList(videos: store.history, emptyText: "Chưa xem video nào",
                          onPlay: { player.play($0, queue: store.history) })
            }
        }
    }

    private var suggestionList: some View {
        List(search.suggestions, id: \.self) { suggestion in
            Button {
                searchFocused = false
                tab = .home
                search.submit(suggestion)
            } label: {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    Text(suggestion)
                    Spacer()
                    Image(systemName: "arrow.up.left").foregroundStyle(.secondary)
                        .onTapGesture { search.query = suggestion + " " }
                }
            }
            .buttonStyle(.plain)
        }
        .listStyle(.plain)
    }

    private var homeFeed: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(home.categories) { category in
                        let isSelected = category.id == home.selectedID
                        Button(category.title) { home.selectedID = category.id }
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(isSelected ? Color(.systemBackground) : Color.primary)
                            .background(isSelected ? Color.primary : Color(.secondarySystemBackground),
                                        in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 6)
            }

            VideoList(videos: home.items,
                      emptyText: home.isLoading ? nil : (home.errorMessage ?? "Không có video"),
                      onPlay: { player.play($0, queue: home.items) },
                      onAppearLast: { home.loadMoreIfNeeded(after: $0) },
                      onRefresh: { home.load(force: true) })
        }
    }
}

// MARK: - Video list

private struct VideoList: View {
    let videos: [Video]
    /// nil while loading (shows a spinner).
    let emptyText: String?
    let onPlay: @MainActor (Video) -> Void
    var onAppearLast: (@MainActor (Video) -> Void)? = nil
    var onRefresh: (@MainActor () -> Void)? = nil

    // Not private: a private stored property would make the memberwise init private.
    @ObservedObject var player = PlayerController.shared
    @ObservedObject var store = VideoStore.shared

    var body: some View {
        List(videos) { video in
            Button { onPlay(video) } label: {
                VideoRow(video: video, isPlaying: video.id == player.currentVideo?.id)
            }
            .buttonStyle(.plain)
            .swipeActions {
                Button(store.isFavorite(video) ? "Bỏ thích" : "Thích") { store.toggleFavorite(video) }
                    .tint(.pink)
            }
            .onAppear { onAppearLast?(video) }
        }
        .listStyle(.plain)
        .refreshable { await MainActor.run { onRefresh?() } }
        .overlay {
            if videos.isEmpty {
                if let emptyText {
                    Text(emptyText).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                } else {
                    ProgressView()
                }
            }
        }
    }
}

private struct VideoRow: View {
    let video: Video
    let isPlaying: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                AsyncImage(url: video.thumbnailURL) { image in
                    image.resizable().aspectRatio(16 / 9, contentMode: .fill)
                } placeholder: {
                    Color.gray.opacity(0.3)
                }
                .frame(width: 140, height: 79)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                if let duration = video.duration {
                    Text(duration)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                        .padding(4)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(video.title).font(.subheadline).lineLimit(2)
                Text(video.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            if isPlaying {
                Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint)
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - UIKit bridges

/// Hosts the single shared WKWebView owned by PlayerController.
struct PlayerWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// System route picker; with prioritizesVideoDevices it lists video-capable AirPlay targets first,
/// including the car display on head units that support CarPlay "video in car".
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = true
        picker.activeTintColor = .systemGreen
        return picker
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

private struct DrivingOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.9)
            VStack(spacing: 8) {
                Image(systemName: "car.side.fill").font(.largeTitle)
                Text(DrivingMonitor.blockedMessage)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .foregroundStyle(.white)
        }
    }
}
