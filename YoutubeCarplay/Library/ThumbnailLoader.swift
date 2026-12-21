import UIKit

/// Small in-memory cache for i.ytimg.com thumbnails (used by CarPlay list items and Now Playing).
@MainActor
final class ThumbnailLoader {
    static let shared = ThumbnailLoader()

    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: [(UIImage?) -> Void]] = [:]

    func image(for video: Video, completion: @escaping (UIImage?) -> Void) {
        if let cached = cache.object(forKey: video.id as NSString) {
            completion(cached)
            return
        }
        if inFlight[video.id] != nil {
            inFlight[video.id]?.append(completion)
            return
        }
        inFlight[video.id] = [completion]

        Task {
            var image: UIImage?
            if let (data, _) = try? await URLSession.shared.data(from: video.thumbnailURL) {
                image = UIImage(data: data)
            }
            if let image { cache.setObject(image, forKey: video.id as NSString) }
            let callbacks = inFlight.removeValue(forKey: video.id) ?? []
            callbacks.forEach { $0(image) }
        }
    }
}
