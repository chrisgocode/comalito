import AVFAudio
import Foundation

/// Reads and writes the recordings.
///
/// While someone talks, plain samples go to a `.caf` file, which can be read even if the app dies halfway.
/// An `.m4a` can't: its index is written last. So it is made afterwards.
public enum AudioFiles {
    public enum Failure: Error { case unreadable }

    /// Where a recording in progress is kept.
    public static func unfinishedURL(for memo: URL) -> URL {
        memo.deletingPathExtension().appendingPathExtension("caf")
    }

    /// Opens a file to record into. 16-bit mono takes about 3 MB a minute until it is compressed.
    public static func startRecording(to url: URL, from format: AVAudioFormat) throws -> AVAudioFile {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        ]
        return try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    /// Writes any audio file as a small mono `.m4a` and returns its length. Used for recordings and imported memos.
    @concurrent public static func compress(_ source: URL, to target: URL) async throws -> TimeInterval {
        let input = try AVAudioFile(forReading: source)
        guard input.length > 0,
            let mono = AVAudioFormat(standardFormatWithSampleRate: input.processingFormat.sampleRate, channels: 1)
        else { throw Failure.unreadable }
        let working = target.deletingPathExtension().appendingPathExtension("part.m4a")
        try? FileManager.default.removeItem(at: working)
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: mono.sampleRate, AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
            ]
            let output = try AVAudioFile(forWriting: working, settings: settings)
            guard let converter = AVAudioConverter(from: input.processingFormat, to: mono) else {
                throw Failure.unreadable
            }
            let frames: AVAudioFrameCount = 16_384
            while input.framePosition < input.length {
                try Task.checkCancellation()
                guard let part = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: frames),
                    let mixed = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: frames)
                else { throw Failure.unreadable }
                try input.read(into: part, frameCount: frames)
                if part.frameLength == 0 { break }
                try converter.convert(to: mixed, from: part)
                try output.write(from: mixed)
            }
            output.close()
        } catch {
            try? FileManager.default.removeItem(at: working)
            throw error
        }
        // Appears under its real name only when complete.
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: working, to: target)
        return Double(input.length) / input.processingFormat.sampleRate
    }
}

extension Library {
    /// Compresses audio into the library and starts its record. `name` is what someone called the file.
    public func addMemo(_ id: UUID, from source: URL, name: String? = nil) async throws {
        let duration = try await AudioFiles.compress(source, to: memoURL(id))
        try addMemo(id, duration: duration, name: name)
    }

    /// Finds recordings that were cut off by a crash or a flat battery, and keeps them.
    public func recoverRecordings() async {
        let memos = folder.appending(path: "memos")
        let files = (try? FileManager.default.contentsOfDirectory(at: memos, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "caf" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { continue }
            do {
                if memo(id) == nil { try await addMemo(id, from: file) }
                try FileManager.default.removeItem(at: file)
            } catch AudioFiles.Failure.unreadable {
                // Nothing was recorded yet.
                try? FileManager.default.removeItem(at: file)
            } catch {
                // Kept for the next launch.
            }
        }
    }
}
