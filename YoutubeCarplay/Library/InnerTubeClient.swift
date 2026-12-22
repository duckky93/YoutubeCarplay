import Foundation

/// Talks to the same internal JSON API ("InnerTube", /youtubei/v1/...) that youtube.com uses in the
/// browser, so search works by name exactly like on the website, with no API key.
///
/// ⚠️ This API is undocumented and not covered by YouTube's API terms. YouTube can change it at any
/// time; if search stops returning results, bump `clientVersion` or update `InnerTubeParser`.
/// Playback itself still goes through the official IFrame embed player.
struct InnerTubeClient {
    struct Page {
        var videos: [Video]
        var continuation: String?
    }

    enum Filter {
        case none, videosOnly, live

        /// Same values youtube.com puts in `sp=` when you pick a search filter.
        var params: String? {
            switch self {
            case .none: return nil
            case .videosOnly: return "EgIQAQ=="   // Type: Video
            case .live: return "EgJAAQ=="         // Features: Live
            }
        }
    }

    static let shared = InnerTubeClient()

    private let baseURL = URL(string: "https://www.youtube.com/youtubei/v1/")!
    private let clientVersion = "2.20251201.01.00"

    private var language: String { Locale.current.language.languageCode?.identifier ?? "vi" }
    private var region: String { Locale.current.region?.identifier ?? "VN" }

    // MARK: Endpoints

    /// Search by keyword (song, channel, topic…), like the search box on youtube.com.
    func search(_ query: String, filter: Filter = .videosOnly) async throws -> Page {
        var body: [String: Any] = ["query": query]
        if let params = filter.params { body["params"] = params }
        let json = try await post("search", body: body)
        return InnerTubeParser.parse(json)
    }

    /// Next page of a previous `search` (pass `Page.continuation`).
    func searchContinuation(_ token: String) async throws -> Page {
        let json = try await post("search", body: ["continuation": token])
        return InnerTubeParser.parse(json)
    }

    /// "Up next" / related videos shown beside a video on youtube.com. Works without signing in,
    /// so it is used to build the personalised home feed from watch history.
    func related(to videoID: String) async throws -> [Video] {
        let json = try await post("next", body: ["videoId": videoID])
        guard let root = json as? [String: Any],
              let contents = root["contents"] as? [String: Any],
              let watchNext = contents["twoColumnWatchNextResults"] as? [String: Any],
              let secondary = watchNext["secondaryResults"] else {
            return []
        }
        return InnerTubeParser.parse(secondary).videos.filter { $0.id != videoID }
    }

    /// Autocomplete suggestions, like the dropdown under the youtube.com search box.
    func suggestions(for query: String) async -> [String] {
        var components = URLComponents(string: "https://suggestqueries.google.com/complete/search")!
        components.queryItems = [
            .init(name: "client", value: "firefox"),
            .init(name: "ds", value: "yt"),
            .init(name: "hl", value: language),
            .init(name: "ie", value: "utf-8"),
            .init(name: "oe", value: "utf-8"),
            .init(name: "q", value: query),
        ]
        guard let url = components.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
              json.count > 1,
              let list = json[1] as? [String] else { return [] }
        return list
    }

    // MARK: Transport

    private func post(_ endpoint: String, body: [String: Any]) async throws -> Any {
        var payload = body
        payload["context"] = [
            "client": [
                "clientName": "WEB",
                "clientVersion": clientVersion,
                "hl": language,
                "gl": region,
            ],
        ]

        var request = URLRequest(url: baseURL.appendingPathComponent(endpoint)
            .appending(queryItems: [URLQueryItem(name: "prettyPrint", value: "false")]))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "YouTube trả lỗi HTTP \(http.statusCode)."])
        }
        return try JSONSerialization.jsonObject(with: data)
    }
}

/// Pulls videos out of InnerTube responses. The response layout differs per page and changes over
/// time, so instead of following fixed paths it walks the whole tree and picks up the two
/// renderers youtube.com currently uses for a video card:
/// - `videoRenderer` (search results)
/// - `lockupViewModel` with contentType LOCKUP_CONTENT_TYPE_VIDEO (related videos, newer layouts)
/// Shorts, playlists, mixes, channels and ads are skipped.
enum InnerTubeParser {
    static func parse(_ root: Any) -> InnerTubeClient.Page {
        var videos: [Video] = []
        var seen = Set<String>()
        var continuation: String?

        func add(_ video: Video?) {
            guard let video, !video.id.isEmpty, seen.insert(video.id).inserted else { return }
            videos.append(video)
        }

        func walk(_ node: Any) {
            if let array = node as? [Any] {
                array.forEach(walk)
                return
            }
            guard let dict = node as? [String: Any] else { return }

            for (key, value) in dict {
                switch key {
                case "videoRenderer":
                    add(videoRenderer(value))
                case "lockupViewModel":
                    if let video = lockup(value) { add(video) } else { walk(value) }
                case "continuationItemRenderer":
                    if continuation == nil {
                        continuation = string(value, "continuationEndpoint", "continuationCommand", "token")
                    }
                default:
                    walk(value)
                }
            }
        }

        walk(root)
        return .init(videos: videos, continuation: continuation)
    }

    private static func videoRenderer(_ node: Any) -> Video? {
        guard let r = node as? [String: Any], let id = r["videoId"] as? String else { return nil }
        let title = text(r["title"])
        guard !title.isEmpty else { return nil }
        let views = text(r["shortViewCountText"]).isEmpty ? text(r["viewCountText"]) : text(r["shortViewCountText"])
        return Video(id: id,
                     title: title,
                     channel: text(r["ownerText"] ?? r["longBylineText"]),
                     duration: nonEmpty(text(r["lengthText"])),
                     viewCount: nonEmpty(views),
                     published: nonEmpty(text(r["publishedTimeText"])))
    }

    private static func lockup(_ node: Any) -> Video? {
        guard let r = node as? [String: Any],
              r["contentType"] as? String == "LOCKUP_CONTENT_TYPE_VIDEO",
              let id = r["contentId"] as? String,
              let meta = value(r, "metadata", "lockupMetadataViewModel") as? [String: Any],
              let title = string(meta, "title", "content"), !title.isEmpty else { return nil }

        let rows = (value(meta, "metadata", "contentMetadataViewModel", "metadataRows") as? [[String: Any]]) ?? []
        let parts: [[String]] = rows.map { row in
            ((row["metadataParts"] as? [[String: Any]]) ?? []).compactMap { string($0, "text", "content") }
        }
        return Video(id: id,
                     title: title,
                     channel: parts.first?.first ?? "",
                     duration: firstBadgeText(r["contentImage"]),
                     viewCount: parts.count > 1 ? nonEmpty(parts[1].joined(separator: " • ")) : nil,
                     published: nil)
    }

    // MARK: JSON helpers

    /// Text objects come as {"simpleText": "..."}, {"runs": [{"text": "..."}]} or {"content": "..."}.
    private static func text(_ node: Any?) -> String {
        guard let dict = node as? [String: Any] else { return "" }
        if let simple = dict["simpleText"] as? String { return simple }
        if let runs = dict["runs"] as? [[String: Any]] { return runs.compactMap { $0["text"] as? String }.joined() }
        if let content = dict["content"] as? String { return content }
        return ""
    }

    private static func value(_ node: Any?, _ path: String...) -> Any? {
        path.reduce(node) { ($0 as? [String: Any])?[$1] }
    }

    private static func string(_ node: Any?, _ path: String...) -> String? {
        path.reduce(node) { ($0 as? [String: Any])?[$1] } as? String
    }

    private static func firstBadgeText(_ node: Any?) -> String? {
        if let dict = node as? [String: Any] {
            if let badge = dict["thumbnailBadgeViewModel"] as? [String: Any] {
                return nonEmpty(badge["text"] as? String ?? "")
            }
            for child in dict.values { if let found = firstBadgeText(child) { return found } }
        } else if let array = node as? [Any] {
            for child in array { if let found = firstBadgeText(child) { return found } }
        }
        return nil
    }

    private static func nonEmpty(_ s: String) -> String? { s.isEmpty ? nil : s }
}
