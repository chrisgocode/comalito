import AVFAudio
import Foundation
import Speech

/// Shows words while someone is talking. This is for the screen only: the recipe is written from the recording,
/// so a missed word here loses nothing.
public final class LiveListener: Sendable {
    /// The words so far. Changes as the speech model makes up its mind.
    public let transcripts: AsyncStream<Transcript>

    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private let work: Task<Void, Never>

    public init() async throws {
        let recognizers = try await Transcriber.recognizers(live: true)
        let modules = recognizers.map(\.module)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else {
            throw Transcriber.Failure.unavailable
        }
        self.format = format
        analyzer = SpeechAnalyzer(modules: modules)
        try await analyzer.setContext(Transcriber.kitchenWords)
        let (inputs, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.input = input
        let (transcripts, output) = AsyncStream.makeStream(of: Transcript.self, bufferingPolicy: .bufferingNewest(1))
        self.transcripts = transcripts
        try await analyzer.start(inputSequence: inputs)
        work = Task {
            let board = Board(output: output)
            await withTaskGroup { group in
                for recognizer in recognizers {
                    group.addTask {
                        do {
                            for try await part in recognizer.parts() {
                                await board.add(part, language: recognizer.language)
                            }
                        } catch {
                            // One language failing leaves the other listening.
                        }
                    }
                }
            }
            output.finish()
        }
    }

    /// Makes a converter from the microphone's format. Call from one thread at a time.
    public func makeFeed(from source: AVAudioFormat) -> Feed? {
        Feed(from: source, to: format, input: input)
    }

    public func stop() async {
        input.finish()
        await analyzer.cancelAndFinishNow()
        work.cancel()
    }

    /// Converts microphone buffers to what the speech model wants. Used only on the audio thread.
    public final class Feed: @unchecked Sendable {
        private let converter: AVAudioConverter
        private let format: AVAudioFormat
        private let input: AsyncStream<AnalyzerInput>.Continuation

        fileprivate init?(
            from source: AVAudioFormat,
            to format: AVAudioFormat,
            input: AsyncStream<AnalyzerInput>.Continuation
        ) {
            guard let converter = AVAudioConverter(from: source, to: format) else { return nil }
            converter.primeMethod = .none
            self.converter = converter
            self.format = format
            self.input = input
        }

        public func append(_ buffer: AVAudioPCMBuffer) {
            let ratio = format.sampleRate / buffer.format.sampleRate
            let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
            guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
            nonisolated(unsafe) var next: AVAudioPCMBuffer? = buffer
            converter.convert(to: converted, error: nil) { _, status in
                defer { next = nil }
                status.pointee = next == nil ? .noDataNow : .haveData
                return next
            }
            if converted.frameLength > 0 { input.yield(AnalyzerInput(buffer: converted)) }
        }
    }

    private actor Board {
        private var hearings: [String: Hearing] = [:]
        private var current: String?
        private let output: AsyncStream<Transcript>.Continuation

        init(output: AsyncStream<Transcript>.Continuation) { self.output = output }

        func add(_ part: Recognizer.Part, language: String) {
            hearings[language, default: Hearing(language: language)].add(part)
            output.yield(Hearing.best(of: Array(hearings.values)))
        }
    }
}
