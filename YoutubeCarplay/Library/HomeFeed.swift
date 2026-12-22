import Foundation

/// The default screen (search box empty): a YouTube-style home feed with category chips.
///
/// youtube.com's real home feed needs a signed-in account (logged out it is empty), so
/// "Dành cho bạn" is built from the related videos of what you watched recently, the same way
/// YouTube's own suggestions work. The other chips are keyword searches.
@MainActor
final class HomeFeed: ObservableObject {
    static let shared = HomeFeed()

    struct Category: Hashable, Identifiable {
        let id: String
        let title: String
        let query: String?          // nil = personalised feed
        var filter: InnerTubeClient.Filter = .videosOnly
    }

    static let forYouID = "forYou"

    let categories: [Category] = [
        Category(id: HomeFeed.forYouID, title: "Dành cho bạn", query: nil),
        Category(id: "music", title: "Âm nhạc", query: "nhạc Việt mới nhất"),
        Category(id: "news", title: "Tin tức", query: "tin tức mới nhất hôm nay"),
        Category(id: "live", title: "Trực tiếp", query: "trực tiếp", filter: .live),
        Category(id: "comedy", title: "Hài", query: "hài hước mới nhất"),
        Category(id: "podcast", title: "Podcast", query: "podcast tiếng Việt"),
        Category(id: "sports", title: "Thể thao", query: "bóng đá highlights"),
        Category(id: "travel", title: "Du lịch", query: "du lịch Việt Nam"),
    ]

    /// Shown in "Dành cho bạn" until there is watch history to base it on.
    private let starterQuery = "nhạc Việt thịnh hành"

    @Published var selectedID: String = HomeFeed.forYouID {
        didSet { if selectedID != oldValue { load() } }
    }
    /// Loaded videos per category ID. CarPlay reads `feeds[forYouID]`.
    @Published private(set) var feeds: [String: [Video]] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private var continuations: [String: String] = [:]
    private var loadingMore = false
    private var generation = 0

    private let client = InnerTubeClient.shared

    var items: [Video] { feeds[selectedID] ?? [] }
    var selected: Category { categories.first { $0.id == selectedID } ?? categories[0] }

    // MARK: Loading

    /// Loads the selected category; cached results are kept unless `force` is set (pull to refresh).
    func load(force: Bool = false) {
        let category = selected
        if !force, feeds[category.id]?.isEmpty == false { return }

        generation += 1
        let current = generation
        isLoading = true
        errorMessage = nil

        Task {
            do {
                let page = try await fetch(category)
                guard current == generation else { return }
                feeds[category.id] = page.videos
                continuations[category.id] = page.continuation
            } catch {
                guard current == generation else { return }
                errorMessage = "Không tải được danh sách: \(error.localizedDescription)"
            }
            if current == generation { isLoading = false }
        }
    }

    /// Infinite scroll: call when the last row appears.
    func loadMoreIfNeeded(after video: Video) {
        let id = selectedID
        guard !loadingMore, video.id == feeds[id]?.last?.id, let token = continuations[id] else { return }
        loadingMore = true
        Task {
            defer { loadingMore = false }
            guard let page = try? await client.searchContinuation(token) else { return }
            let existing = Set((feeds[id] ?? []).map(\.id))
            feeds[id, default: []].append(contentsOf: page.videos.filter { !existing.contains($0.id) })
            continuations[id] = page.continuation
        }
    }

    /// Makes sure "Dành cho bạn" has content (used when CarPlay connects).
    func loadForYouIfNeeded() {
        guard feeds[Self.forYouID]?.isEmpty != false else { return }
        let saved = selectedID
        if saved == Self.forYouID {
            load()
        } else {
            Task {
                if let page = try? await fetch(categories[0]) { feeds[Self.forYouID] = page.videos }
            }
        }
    }

    private func fetch(_ category: Category) async throws -> InnerTubeClient.Page {
        if let query = category.query {
            return try await client.search(query, filter: category.filter)
        }
        let personal = await personalisedFeed()
        if !personal.isEmpty { return .init(videos: personal, continuation: nil) }
        return try await client.search(starterQuery)
    }

    /// Related videos of the last few watched videos, interleaved so no single seed dominates.
    private func personalisedFeed() async -> [Video] {
        let seeds = VideoStore.shared.history.prefix(4).map(\.id)
        guard !seeds.isEmpty else { return [] }
        let watched = Set(VideoStore.shared.history.prefix(20).map(\.id))
        let client = self.client

        let lists: [[Video]] = await withTaskGroup(of: (Int, [Video]).self) { group in
            for (index, id) in seeds.enumerated() {
                group.addTask { (index, (try? await client.related(to: id)) ?? []) }
            }
            var results = Array(repeating: [Video](), count: seeds.count)
            for await (index, videos) in group { results[index] = videos }
            return results
        }

        var feed: [Video] = []
        var seen = watched
        let longest = lists.map(\.count).max() ?? 0
        for row in 0..<longest {
            for list in lists where row < list.count {
                let video = list[row]
                if seen.insert(video.id).inserted { feed.append(video) }
            }
        }
        return feed
    }
}
