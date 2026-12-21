import Foundation

struct Video: Codable, Hashable, Identifiable {
    let id: String          // YouTube video ID (11 chars)
    var title: String
    var channel: String

    var thumbnailURL: URL {
        URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")!
    }

    /// Accepts a bare ID or any common YouTube URL form:
    /// youtube.com/watch?v=ID, youtu.be/ID, youtube.com/shorts/ID, youtube.com/embed/ID, youtube.com/live/ID
    static func extractID(from input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if isValidID(text) { return text }

        guard let components = URLComponents(string: text),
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

    private static func isValidID(_ s: String) -> Bool {
        s.count == 11 && s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } && s.allSatisfy(\.isASCII)
    }
}
