import Foundation

struct Video: Codable, Hashable, Identifiable {
    let id: String          // YouTube video ID (11 chars)
    var title: String
    var channel: String
    // Display-only metadata from search/related results (absent in old saved data).
    var duration: String? = nil     // "4:39", nil for live streams
    var viewCount: String? = nil    // "471 Tr lượt xem"
    var published: String? = nil    // "9 năm trước"

    var thumbnailURL: URL {
        URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")!
    }

    /// "Kênh • 471 Tr lượt xem • 9 năm trước"
    var subtitle: String {
        [channel, viewCount, published]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " • ")
    }

    /// Extracts the video ID from a YouTube link. Plain text is never treated as an ID:
    /// anything that isn't a link is searched by name.
    /// Accepts youtube.com/watch?v=ID, youtu.be/ID, youtube.com/shorts/ID, /embed/ID, /live/ID.
    static func extractID(from input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains("youtu"),
              let components = URLComponents(string: text.hasPrefix("http") ? text : "https://\(text)"),
              let host = components.host?.lowercased() else { return nil }

        if host.hasSuffix("youtu.be") {
            let candidate = String(components.path.dropFirst())
            return isValidID(candidate) ? candidate : nil
        }
        guard host.hasSuffix("youtube.com") || host.hasSuffix("youtube-nocookie.com") else { return nil }

        if let v = components.queryItems?.first(where: { $0.name == "v" })?.value, isValidID(v) {
            return v
        }
        let parts = components.path.split(separator: "/").map(String.init)
        if parts.count >= 2, ["shorts", "embed", "live", "v"].contains(parts[0]), isValidID(parts[1]) {
            return parts[1]
        }
        return nil
    }

    static func isValidID(_ s: String) -> Bool {
        s.count == 11 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}
