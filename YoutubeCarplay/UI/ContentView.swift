import AVKit
import SwiftUI
import WebKit

struct ContentView: View {
    @ObservedObject private var player = PlayerController.shared
    @ObservedObject private var store = VideoStore.shared
    @ObservedObject private var driving = DrivingMonitor.shared

    private enum Tab: String, CaseIterable { case search = "Tìm kiếm", favorites = "Yêu thích", history = "Lịch sử" }

    @State private var tab: Tab = .search
    @State private var query = ""
    @State private var results: [Video] = []
    @State private var isSearching = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                PlayerWebView(webView: player.webView)
                if driving.isMoving {
                    DrivingOverlay()
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .background(Color.black)

            controls
            Divider()

            VStack(spacing: 8) {
                searchField
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            list
        }
        .alert("Thông báo", isPresented: Binding(
            get: { player.lastError != nil },
            set: { if !$0 { player.lastError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(player.lastError ?? "")
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 24) {
            Button { player.playPrevious() } label: { Image(systemName: "backward.fill") }
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2)
            }
            Button { player.playNext() } label: { Image(systemName: "forward.fill") }

            if let video = player.currentVideo {
                Button { store.toggleFavorite(video) } label: {
                    Image(systemName: store.isFavorite(video) ? "heart.fill" : "heart")
                }
            }

            Spacer()

            if player.isExternalPlayback {
                Label("Đang phát trên màn hình xe", systemImage: "car.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
            // Pick the car display (or any AirPlay video receiver) as the video route.
            AirPlayButton().frame(width: 36, height: 36)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }

    // MARK: Search

    private var searchField: some View {
        HStack {
            TextField("Dán link YouTube hoặc nhập từ khoá", text: $query)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit(submit)
            if isSearching { ProgressView() }
        }
    }

    private func submit() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        if let id = Video.extractID(from: text) {
            player.play(Video(id: id, title: "YouTube", channel: ""))
            query = ""
            return
        }

        tab = .search
        isSearching = true
        Task {
            defer { isSearching = false }
            do {
                results = try await YouTubeSearchService().search(text)
            } catch {
                player.lastError = error.localizedDescription
            }
        }
    }

    // MARK: Lists

    private var currentList: [Video] {
        switch tab {
        case .search: return results
        case .favorites: return store.favorites
        case .history: return store.history
        }
    }

    private var list: some View {
        List(currentList) { video in
            Button {
                player.play(video, queue: currentList)
            } label: {
                HStack(spacing: 12) {
                    AsyncImage(url: video.thumbnailURL) { image in
                        image.resizable().aspectRatio(16 / 9, contentMode: .fill)
                    } placeholder: {
                        Color.gray.opacity(0.3)
                    }
                    .frame(width: 112, height: 63)
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(video.title).font(.subheadline).lineLimit(2)
                        Text(video.channel).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if video.id == player.currentVideo?.id {
                        Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint)
                    }
                }
            }
            .buttonStyle(.plain)
            .swipeActions {
                Button(store.isFavorite(video) ? "Bỏ thích" : "Thích") { store.toggleFavorite(video) }
                    .tint(.pink)
            }
        }
        .listStyle(.plain)
        .overlay {
            if currentList.isEmpty {
                Text(tab == .search ? "Dán link YouTube hoặc tìm kiếm để bắt đầu" : "Chưa có video")
                    .foregroundStyle(.secondary)
            }
        }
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
