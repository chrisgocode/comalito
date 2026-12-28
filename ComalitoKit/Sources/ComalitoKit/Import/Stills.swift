import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension RecipePage {
    /// Sheets of small pictures from a video, read left to right and down.
    struct Previews: Codable, Hashable, Sendable {
        var sheets: [String]
        var width: Int
        var height: Int
        var count: Int
        var columns: Int
        var rows: Int
    }
}

/// Pictures from a video, spread evenly over it.
enum Stills {
    /// The most that our server's model looks at in one go.
    static let most = 32
    /// Enough to tell parsley from cilantro, and small enough to send over a phone's connection.
    private static let size = CGSize(width: 480, height: 768)
    private static let quality = 0.6

    @concurrent static func of(video: URL) async throws -> [Data] {
        let asset = AVURLAsset(url: video)
        let length = try await asset.load(.duration).seconds
        guard length > 0, try await !asset.loadTracks(withMediaType: .video).isEmpty else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = size
        let tolerance = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let count = min(most, max(1, Int(length)))
        let times = (0..<count).map {
            CMTime(seconds: length * (Double($0) + 0.5) / Double(count), preferredTimescale: 600)
        }
        var stills: [(time: CMTime, jpeg: Data)] = []
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            guard let image = try? result.image, let jpeg = jpeg(image) else { continue }
            stills.append((result.requestedTime, jpeg))
        }
        return stills.sorted { $0.time < $1.time }.map(\.jpeg)
    }

    @concurrent static func of(_ previews: RecipePage.Previews) async throws -> [Data] {
        let perSheet = previews.columns * previews.rows
        guard perSheet > 0, previews.width > 0, previews.height > 0, previews.count > 0 else { return [] }
        let wanted = evenly(previews.count)
        var stills: [Data] = []
        for (number, address) in previews.sheets.enumerated() {
            let places = wanted.filter { $0 / perSheet == number }.map { $0 % perSheet }
            guard !places.isEmpty, let url = URL(string: address) else { continue }
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { continue }
            for place in places {
                let part = CGRect(
                    x: place % previews.columns * previews.width,
                    y: place / previews.columns * previews.height,
                    width: previews.width,
                    height: previews.height
                )
                // The model sees more in a picture that isn't tiny.
                if let still = sheet.cropping(to: part).flatMap({ enlarged($0, 3) }).flatMap(jpeg) {
                    stills.append(still)
                }
            }
        }
        return stills
    }

    /// Which of `count` pictures to use when there are too many.
    static func evenly(_ count: Int) -> [Int] {
        guard count > most else { return Array(0..<max(0, count)) }
        return (0..<most).map { $0 * (count - 1) / (most - 1) }
    }

    private static func enlarged(_ image: CGImage, _ times: Int) -> CGImage? {
        let (width, height) = (image.width * times, image.height * times)
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
        context?.interpolationQuality = .high
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context?.makeImage()
    }

    private static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        let type = UTType.jpeg.identifier as CFString
        guard let file = CGImageDestinationCreateWithData(data, type, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}
