import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Prepares photos of finished meals.
public enum PhotoFiles {
    public enum Failure: Error { case unreadable }

    public struct Prepared: Sendable {
        public var large: Data
        public var small: Data
        public var crop: PhotoCrop
    }

    /// Makes both sizes, upright and without any metadata, so no photo ever carries where it was taken.
    @concurrent public static func prepare(_ data: Data) async throws -> Prepared {
        let large = try resized(data, to: 2048)
        let small = try resized(data, to: 480)
        return Prepared(large: try jpeg(large), small: try jpeg(small), crop: findPlate(in: small))
    }

    private static func resized(_ data: Data, to size: Int) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: size,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw Failure.unreadable }
        return image
    }

    /// Encodes pixels only. Nothing from the original file is copied over.
    private static func jpeg(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard
            let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure.unreadable }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw Failure.unreadable }
        return data as Data
    }

    /// Centres the circle on what stands out in the photo, which is nearly always the plate. Otherwise the middle.
    private static func findPlate(in image: CGImage) -> PhotoCrop {
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        guard
            let box = request.results?.first?.salientObjects?.map(\.boundingBox).reduce(CGRect.null, { $0.union($1) }),
            !box.isNull
        else { return .centred }
        let width = Double(image.width)
        let height = Double(image.height)
        let shorter = min(width, height)
        // Close to the whole short side: plates usually fill the photo, and the box tends to hug the food.
        let radius = min(0.5, max(0.36, max(box.width * width, box.height * height) / shorter * 0.6))
        let marginX = radius * shorter / width
        let marginY = radius * shorter / height
        return PhotoCrop(
            x: min(max(box.midX, marginX), 1 - marginX),
            // Vision counts from the bottom.
            y: min(max(1 - box.midY, marginY), 1 - marginY),
            radius: radius
        )
    }
}
