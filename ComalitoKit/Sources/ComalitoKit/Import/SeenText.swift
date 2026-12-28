import AVFoundation
import CoreGraphics
import Foundation
import Vision

/// Reads text in photos and videos, on this phone.
enum SeenText {
    /// A recipe card, a page of a cookbook or a screenshot. Several photos are read in order.
    @concurrent static func read(photos: [URL]) async throws -> String {
        var pages: [String] = []
        for photo in photos {
            try Task.checkCancellation()
            // Keeps columns and lists together, but finds nothing on some photos that aren't a flat page.
            let documents = try? await RecognizeDocumentsRequest().perform(on: photo)
            var text = documents?.map(\.document.text.transcript).joined(separator: "\n") ?? ""
            if text.isEmpty {
                let lines = try await RecognizeTextRequest().perform(on: photo)
                text = lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            }
            pages.append(text)
        }
        return pages.joined(separator: "\n")
    }

    /// What a cooking video shows on screen. Many never say their amounts.
    @concurrent static func read(video: URL) async throws -> String {
        let asset = AVURLAsset(url: video)
        let length = try await asset.load(.duration).seconds
        guard length > 0, try await !asset.loadTracks(withMediaType: .video).isEmpty else { return "" }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        // Otherwise it takes the nearest key frame, which can skip what was on screen for three seconds.
        let tolerance = CMTime(seconds: 0.4, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let step = max(1.5, length / 80)
        let times = stride(from: 0.3, to: length, by: step).map { CMTime(seconds: $0, preferredTimescale: 600) }
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        var lines: [String] = []
        var known: Set<String> = []
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            guard let image = try? result.image, let found = try? await request.perform(on: image) else { continue }
            for text in found.compactMap({ $0.topCandidates(1).first }) where text.confidence > 0.4 {
                // The same words stay on screen for many frames, and a letter may be read differently.
                let key = Words.stems(in: text.string).joined(separator: " ")
                guard key.count > 1, known.insert(key).inserted else { continue }
                lines.append(text.string)
            }
        }
        return lines.joined(separator: "\n")
    }
}
