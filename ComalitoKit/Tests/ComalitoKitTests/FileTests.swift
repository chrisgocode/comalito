import AVFAudio
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import ComalitoKit

@MainActor @Suite struct FileTests {
    @Test func `a recording cut off by a crash is recovered`() async throws {
        let library = try temporaryLibrary()
        let id = UUID()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let unfinished = AudioFiles.unfinishedURL(for: library.memoURL(id))
        let file = try AudioFiles.startRecording(to: unfinished, from: format)
        let second = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        second.frameLength = 48_000
        for _ in 0..<3 { try file.write(from: second) }
        // Take the bytes as they are on disk now, with the file still open, like a crash would leave them.
        let cutOff = try Data(contentsOf: unfinished)
        file.close()
        try cutOff.write(to: unfinished)

        await library.recoverRecordings()
        let memo = try #require(library.memo(id))
        #expect(memo.duration >= 2)
        #expect(FileManager.default.fileExists(atPath: library.memoURL(id).path))
        #expect(!FileManager.default.fileExists(atPath: unfinished.path))
    }

    @Test func `photos lose their location and get both sizes`() async throws {
        let context = try #require(
            CGContext(
                data: nil,
                width: 3000,
                height: 2000,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        )
        let image = try #require(context.makeImage())
        let original = NSMutableData()
        let target = try #require(
            CGImageDestinationCreateWithData(original, UTType.jpeg.identifier as CFString, 1, nil)
        )
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 30.2, kCGImagePropertyGPSLongitude: 97.7]
        CGImageDestinationAddImage(target, image, [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        #expect(CGImageDestinationFinalize(target))
        func properties(_ data: Data) throws -> [CFString: Any] {
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        }
        #expect(try properties(original as Data)[kCGImagePropertyGPSDictionary] != nil)

        let prepared = try await PhotoFiles.prepare(original as Data)
        #expect(try properties(prepared.large)[kCGImagePropertyGPSDictionary] == nil)
        #expect(try properties(prepared.large)[kCGImagePropertyPixelWidth] as? Int == 2048)
        #expect(try properties(prepared.small)[kCGImagePropertyPixelWidth] as? Int == 480)
    }
}
