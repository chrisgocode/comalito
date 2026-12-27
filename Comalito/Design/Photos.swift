import ComalitoKit
import SwiftUI
import UIKit

/// Loads and decodes photos away from the main thread.
struct PhotoLoader {
    /// Smaller than the file, for a long page of large photos.
    var longestSide: CGFloat?
    var data: @MainActor (UUID, Library.PhotoSize) async -> Data? = { _, _ in nil }

    func load(_ id: UUID, _ size: Library.PhotoSize) async -> UIImage? {
        if let image = PhotoCache.shared.image(id, size) { return image }
        guard let data = await data(id, size), let image = await Self.decode(data, longestSide) else { return nil }
        PhotoCache.shared.insert(image, id, size)
        return image
    }

    @concurrent private nonisolated static func decode(_ data: Data, _ longestSide: CGFloat?) async -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height)
        guard let longestSide, longest > longestSide else { return image.preparingForDisplay() }
        let scale = longestSide / longest
        return image.preparingThumbnail(of: CGSize(width: image.size.width * scale, height: image.size.height * scale))
    }
}

/// Decoded photos that were shown recently. The system empties it when memory runs low.
final class PhotoCache {
    static let shared = PhotoCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() { cache.totalCostLimit = 80_000_000 }

    private func key(_ id: UUID, _ size: Library.PhotoSize) -> NSString { "\(id)/\(size.rawValue)" as NSString }

    func image(_ id: UUID, _ size: Library.PhotoSize) -> UIImage? { cache.object(forKey: key(id, size)) }

    func insert(_ image: UIImage, _ id: UUID, _ size: Library.PhotoSize) {
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        cache.setObject(image, forKey: key(id, size), cost: Int(pixels * 4))
    }
}

extension EnvironmentValues {
    @Entry var photos = PhotoLoader()
}
