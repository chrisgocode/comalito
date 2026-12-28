import AVFoundation
import Foundation

/// Watches a page's video, for recipes that are only said or shown in it.
struct WatchedVideo: Sendable {
    /// What is said, then what is written on screen.
    var words = ""
    /// JPEG files in the order of the video, for when the words aren't a recipe.
    var stills: [Data] = []

    private static let largest: Int64 = 300_000_000

    /// The video is erased right after.
    @concurrent static func watch(_ page: RecipePage) async throws -> WatchedVideo {
        guard let address = page.video.flatMap(URL.init(string:)) else {
            guard let previews = page.previews else { return WatchedVideo() }
            return WatchedVideo(stills: try await Stills.of(previews))
        }
        var request = URLRequest(url: address)
        request.setValue(page.cookies, forHTTPHeaderField: "Cookie")
        request.setValue(page.url, forHTTPHeaderField: "Referer")
        let (download, reply) = try await URLSession.shared.download(for: request)
        let video = download.deletingLastPathComponent().appending(path: "\(UUID().uuidString).mp4")
        try FileManager.default.moveItem(at: download, to: video)
        defer { try? FileManager.default.removeItem(at: video) }
        guard (reply as? HTTPURLResponse)?.statusCode == 200, reply.expectedContentLength < largest else {
            return WatchedVideo()
        }
        let stills = try await Stills.of(video: video)
        let shown = try await SeenText.read(video: video)
        var said = page.spoken
        // A silent video, or a phone without the language yet, still leaves what is shown.
        if said.isEmpty, let sound = try? await AudioFiles.sound(of: video) {
            defer { try? FileManager.default.removeItem(at: sound) }
            said = await words(in: sound)
        }
        try Task.checkCancellation()
        // The page's own subtitles are in its words already.
        let words = [page.spoken.isEmpty ? said : "", shown].filter { !$0.isEmpty }.joined(separator: "\n")
        return WatchedVideo(words: words, stills: stills)
    }

    /// Nothing if it takes too long: a phone that is still getting its languages can need minutes, or never finish.
    private static func words(in sound: URL) async -> String {
        let length = (try? await AVURLAsset(url: sound).load(.duration).seconds) ?? 0
        let (heard, answer) = AsyncStream.makeStream(of: String.self)
        let listening = Task {
            answer.yield((try? await Transcriber.transcribe(sound))?.text ?? "")
            answer.finish()
        }
        let limit = Task {
            try await Task.sleep(for: .seconds(45 + length / 2))
            answer.finish()
        }
        defer {
            listening.cancel()
            limit.cancel()
        }
        for await words in heard { return words }
        return ""
    }
}
