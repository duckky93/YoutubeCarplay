import Foundation

/// Search box state: suggestions while typing, results by name after submitting, infinite scroll.
@MainActor
final class SearchModel: ObservableObject {
    static let shared = SearchModel()

    @Published var query = "" {
        didSet { if query != oldValue { scheduleSuggestions() } }
    }
    /// The query whose results are shown; nil = show the home feed.
    @Published private(set) var submittedQuery: String?
    @Published private(set) var results: [Video] = []
    @Published private(set) var suggestions: [String] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private var continuation: String?
    private var loadingMore = false
    private var generation = 0
    private var suggestionTask: Task<Void, Never>?

    private let client = InnerTubeClient.shared

    var isShowingResults: Bool { submittedQuery != nil }

    /// Search by name, like the youtube.com search box. A pasted YouTube link plays right away.
    func submit(_ text: String? = nil) {
        let term = (text ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }

        if let id = Video.extractID(from: term) {
            PlayerController.shared.play(Video(id: id, title: "YouTube", channel: ""))
            query = ""
            return
        }

        query = term
        suggestionTask?.cancel()
        suggestions = []
        submittedQuery = term
        results = []
        continuation = nil
        errorMessage = nil
        isLoading = true

        generation += 1
        let current = generation
        Task {
            do {
                let page = try await client.search(term)
                guard current == generation else { return }
                results = page.videos
                continuation = page.continuation
                if page.videos.isEmpty { errorMessage = "Không tìm thấy video nào cho “\(term)”." }
            } catch {
                guard current == generation else { return }
                errorMessage = "Tìm kiếm lỗi: \(error.localizedDescription)"
            }
            if current == generation { isLoading = false }
        }
    }

    func loadMoreIfNeeded(after video: Video) {
        guard !loadingMore, video.id == results.last?.id, let token = continuation else { return }
        loadingMore = true
        let current = generation
        Task {
            defer { loadingMore = false }
            guard let page = try? await client.searchContinuation(token), current == generation else { return }
            let existing = Set(results.map(\.id))
            results.append(contentsOf: page.videos.filter { !existing.contains($0.id) })
            continuation = page.continuation
        }
    }

    /// Back to the home feed.
    func clear() {
        generation += 1
        suggestionTask?.cancel()
        query = ""
        submittedQuery = nil
        results = []
        suggestions = []
        continuation = nil
        errorMessage = nil
        isLoading = false
    }

    private func scheduleSuggestions() {
        suggestionTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != submittedQuery, Video.extractID(from: text) == nil else {
            suggestions = []
            return
        }
        suggestionTask = Task { [client] in
            try? await Task.sleep(for: .milliseconds(250))   // debounce typing
            guard !Task.isCancelled else { return }
            let list = await client.suggestions(for: text)
            guard !Task.isCancelled else { return }
            suggestions = list
        }
    }
}
