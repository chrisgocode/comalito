import Foundation

/// Watches a page's video, for recipes that are only said or shown in it.
enum WatchedVideo {
    private static let largest: Int64 = 300_000_000

    /// What is said, then what is shown. The video is erased right after.
    @concurrent static func words(in address: URL) async throws -> String {
        let (download, reply) = try await URLSession.shared.download(from: address)
        let video = download.deletingLastPathComponent().appending(path: "\(UUID().uuidString).mp4")
        try FileManager.default.moveItem(at: download, to: video)
        defer { try? FileManager.default.removeItem(at: video) }
        guard (reply as? HTTPURLResponse)?.statusCode == 200, reply.expectedContentLength < largest else { return "" }
        let shown = try await SeenText.read(video: video)
        var said = ""
        // A silent video, or a phone without the language yet, still leaves what is shown.
        if let sound = try? await AudioFiles.sound(of: video) {
            defer { try? FileManager.default.removeItem(at: sound) }
            said = (try? await Transcriber.transcribe(sound))?.text ?? ""
        }
        try Task.checkCancellation()
        return [said, shown].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
