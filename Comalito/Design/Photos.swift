import ComalitoKit
import SwiftUI
import UIKit

/// Loads and decodes photos away from the main thread.
struct PhotoLoader {
    var data: @MainActor (UUID, Library.PhotoSize) async -> Data? = { _, _ in nil }

    func load(_ id: UUID, _ size: Library.PhotoSize) async -> UIImage? {
        if let image = PhotoCache.shared.image(id, size) { return image }
        guard let data = await data(id, size), let image = await Self.decode(data) else { return nil }
        PhotoCache.shared.insert(image, id, size)
        return image
    }

    @concurrent private nonisolated static func decode(_ data: Data) async -> UIImage? {
        UIImage(data: data)?.preparingForDisplay()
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
