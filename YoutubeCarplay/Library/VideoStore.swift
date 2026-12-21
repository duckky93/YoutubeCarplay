import Foundation
import Combine

/// Favorites + watch history, persisted in UserDefaults.
/// Shared by the phone UI and the CarPlay templates.
@MainActor
final class VideoStore: ObservableObject {
    static let shared = VideoStore()

    @Published private(set) var favorites: [Video] = []
    @Published private(set) var history: [Video] = []

    private let defaults = UserDefaults.standard
    private let favoritesKey = "favorites.v1"
    private let historyKey = "history.v1"
    private let historyLimit = 50

    private init() {
        favorites = load(favoritesKey)
        history = load(historyKey)
    }

    func isFavorite(_ video: Video) -> Bool {
        favorites.contains { $0.id == video.id }
    }

    func toggleFavorite(_ video: Video) {
        if isFavorite(video) {
            favorites.removeAll { $0.id == video.id }
        } else {
            favorites.insert(video, at: 0)
        }
        save(favorites, favoritesKey)
    }

    func recordPlayed(_ video: Video) {
        history.removeAll { $0.id == video.id }
        history.insert(video, at: 0)
        if history.count > historyLimit { history.removeLast(history.count - historyLimit) }
        save(history, historyKey)
    }

    /// Fills in a real title once the player reports it.
    func updateMetadata(id: String, title: String, channel: String) {
        func patch(_ list: inout [Video]) {
            guard let i = list.firstIndex(where: { $0.id == id }) else { return }
            list[i].title = title
            list[i].channel = channel
        }
        patch(&favorites); patch(&history)
        save(favorites, favoritesKey); save(history, historyKey)
    }

    private func load(_ key: String) -> [Video] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Video].self, from: data)) ?? []
    }

    private func save(_ list: [Video], _ key: String) {
        defaults.set(try? JSONEncoder().encode(list), forKey: key)
    }
}
