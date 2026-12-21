import Foundation

/// Search via the official YouTube Data API v3 (needs an API key from Google Cloud Console).
/// Without a key, the app still works with pasted links / IDs.
struct YouTubeSearchService {
    enum SearchError: LocalizedError {
        case missingAPIKey
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .missingAPIKey: return "Chưa cấu hình YouTubeAPIKey trong Info.plist."
            case .http(let code): return "YouTube API lỗi HTTP \(code)."
            }
        }
    }

    var apiKey: String? = {
        let key = Bundle.main.object(forInfoDictionaryKey: "YouTubeAPIKey") as? String
        return (key?.isEmpty == false) ? key : nil
    }()

    func search(_ query: String, maxResults: Int = 20) async throws -> [Video] {
        guard let apiKey else { throw SearchError.missingAPIKey }

        var components = URLComponents(string: "https://www.googleapis.com/youtube/v3/search")!
        components.queryItems = [
            .init(name: "part", value: "snippet"),
            .init(name: "type", value: "video"),
            .init(name: "videoEmbeddable", value: "true"),   // only videos the IFrame player may play
            .init(name: "maxResults", value: String(maxResults)),
            .init(name: "q", value: query),
            .init(name: "key", value: apiKey),
        ]

        let (data, response) = try await URLSession.shared.data(from: components.url!)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw SearchError.http(http.statusCode)
        }

        let decoded = try JSONDecoder().decode(SearchResponse.self, from: data)
        return decoded.items.compactMap { item in
            guard let id = item.id.videoId else { return nil }
            return Video(id: id,
                         title: item.snippet.title.htmlUnescaped,
                         channel: item.snippet.channelTitle.htmlUnescaped)
        }
    }

    private struct SearchResponse: Decodable {
        struct Item: Decodable {
            struct ID: Decodable { let videoId: String? }
            struct Snippet: Decodable { let title: String; let channelTitle: String }
            let id: ID
            let snippet: Snippet
        }
        let items: [Item]
    }
}

private extension String {
    /// The Data API returns titles HTML-escaped (e.g. &#39;).
    var htmlUnescaped: String {
        var s = self
        let map = ["&amp;": "&", "&quot;": "\"", "&#39;": "'", "&lt;": "<", "&gt;": ">"]
        for (k, v) in map { s = s.replacingOccurrences(of: k, with: v) }
        return s
    }
}
