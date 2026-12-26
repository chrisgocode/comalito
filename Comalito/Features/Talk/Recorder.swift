import AVFAudio
import ComalitoKit
import Foundation
import Observation
import Synchronization

/// Records someone talking and shows their words as they come.
///
/// The sound goes straight to disk, so a crash loses nothing. The words on screen are a convenience:
/// if they fail, the recording carries on and the recipe is written from it.
@Observable final class Recorder {
    enum State: Equatable {
        case starting, listening, paused
        /// A call or another app took the microphone.
        case interrupted
        case microphoneOff
        case failed
    }

    private(set) var state = State.starting
    private(set) var transcript: Transcript?
    /// How loud the voice is, 0 to 1.
    private(set) var level = 0.0
    private(set) var length: TimeInterval = 0

    let id = UUID()
    private let library: Library
    @ObservationIgnored private let microphone: any Microphone
    @ObservationIgnored private var listener: LiveListener?
    @ObservationIgnored private var sink: RecordingSink?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []

    init(library: Library) {
        self.library = library
        #if DEBUG && targetEnvironment(simulator)
            microphone = SampleMicrophone()
        #else
            microphone = DeviceMicrophone()
        #endif
    }

    private var file: URL { AudioFiles.unfinishedURL(for: library.memoURL(id)) }

    // MARK: - Controls

    func start() async {
        guard sink == nil else { return }
        guard await microphone.isAllowed() else { return state = .microphoneOff }
        do {
            let format = try microphone.prepare()
            let sink = try RecordingSink(file: file, format: format)
            self.sink = sink
            try microphone.start(into: sink)
            state = .listening
            follow(sink)
            await showWords(from: format, sink: sink)
        } catch {
            microphone.stop()
            state = .failed
        }
    }

    func pause() {
        guard state == .listening else { return }
        microphone.pause()
        state = .paused
    }

    func resume() {
        guard let sink, state == .paused || state == .interrupted else { return }
        do {
            try microphone.start(into: sink)
            state = .listening
        } catch {
            // Still on a call, most likely.
            state = .interrupted
        }
    }

    /// Stops and hands the recording over. It is safe on disk before this returns.
    func finish(with memos: MemoPipeline) async -> Bool {
        await stop()
        do {
            try await library.addMemo(id, from: file)
            try? FileManager.default.removeItem(at: file)
            memos.process(id)
            return true
        } catch {
            // The file stays, and the next launch tries again.
            state = .failed
            return false
        }
    }

    /// Stops and erases the recording.
    func discard() async {
        await stop()
        try? FileManager.default.removeItem(at: file)
    }

    private func stop() async {
        microphone.stop()
        sink?.close()
        sink = nil
        level = 0
        for task in tasks { task.cancel() }
        tasks = []
        await listener?.stop()
        listener = nil
    }

    // MARK: - Following

    private func follow(_ sink: RecordingSink) {
        tasks.append(
            Task {
                for await sound in sink.sounds {
                    // Quick to rise and slower to fall, like a flame.
                    level += (sound.level - level) * (sound.level > level ? 0.7 : 0.35)
                    length = sound.length
                }
            }
        )
        tasks.append(
            Task {
                for await _ in microphone.interruptions where state == .listening {
                    microphone.pause()
                    level = 0
                    state = .interrupted
                }
            }
        )
    }

    private func showWords(from format: AVAudioFormat, sink: RecordingSink) async {
        if let words = microphone.sampleWords {
            tasks.append(Task { for await transcript in words { self.transcript = transcript } })
            return
        }
        guard let listener = try? await LiveListener() else { return }
        guard self.sink != nil, let feed = listener.makeFeed(from: format) else { return await listener.stop() }
        self.listener = listener
        sink.send(to: feed)
        tasks.append(Task { for await transcript in listener.transcripts { self.transcript = transcript } })
    }
}

/// Where sound comes from.
protocol Microphone: AnyObject {
    /// Yields when something else takes the microphone.
    var interruptions: AsyncStream<Void> { get }
    /// Words to show instead of listening. Only in the simulator, which has no speech model.
    var sampleWords: AsyncStream<Transcript>? { get }

    func isAllowed() async -> Bool
    func prepare() throws -> AVAudioFormat
    func start(into sink: RecordingSink) throws
    func pause()
    func stop()
}

final class DeviceMicrophone: Microphone {
    enum Failure: Error { case noInput }

    let interruptions: AsyncStream<Void>
    var sampleWords: AsyncStream<Transcript>? { nil }

    private let engine = AVAudioEngine()
    private let interrupted: AsyncStream<Void>.Continuation
    private var observers: [any NSObjectProtocol] = []

    init() {
        (interruptions, interrupted) = AsyncStream.makeStream()
    }

    func isAllowed() async -> Bool { await AVAudioApplication.requestRecordPermission() }

    func prepare() throws -> AVAudioFormat {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noInput }
        let interrupted = interrupted
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { note in
                let kind = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if kind == AVAudioSession.InterruptionType.began.rawValue { interrupted.yield() }
            },
            // Headphones came or went. The engine has stopped and has to start again with the new input.
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { _ in
                interrupted.yield()
            },
        ]
        return format
    }

    func start(into sink: RecordingSink) throws {
        try AVAudioSession.sharedInstance().setActive(true)
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: input.outputFormat(forBus: 0), block: Self.tap(sink))
        engine.prepare()
        try engine.start()
    }

    /// Made outside the main actor, because the audio thread calls it.
    private nonisolated static func tap(_ sink: RecordingSink) -> AVAudioNodeTapBlock {
        { buffer, _ in sink.append(buffer) }
    }

    func pause() { engine.pause() }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        interrupted.finish()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Takes sound on the audio thread: writes it to disk, measures it, and passes it to the speech model.
nonisolated final class RecordingSink: Sendable {
    struct Sound: Sendable {
        var level: Double
        var length: TimeInterval
    }

    let sounds: AsyncStream<Sound>

    /// Everything the audio thread touches. The lock is only ever contended when recording starts or stops.
    private struct Work {
        var file: AVAudioFile?
        var converter: AVAudioConverter?
        var feed: LiveListener.Feed?
        var frames: AVAudioFramePosition = 0
    }

    private let work: Mutex<Work>
    private let output: AsyncStream<Sound>.Continuation

    init(file: URL, format: AVAudioFormat) throws {
        (sounds, output) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        work = Mutex(Work())
        let opened = Opened(file: try AudioFiles.startRecording(to: file, from: format))
        work.withLock { $0.file = opened.file }
    }

    private struct Opened: @unchecked Sendable { var file: AVAudioFile }
    private struct Passed: @unchecked Sendable { var buffer: AVAudioPCMBuffer }

    func send(to feed: LiveListener.Feed) { work.withLock { $0.feed = feed } }

    func append(_ buffer: AVAudioPCMBuffer) {
        let passed = Passed(buffer: buffer)
        work.withLock { work in
            guard let file = work.file, let mono = Self.convert(passed.buffer, for: file, with: &work.converter) else {
                return
            }
            do {
                try file.write(from: mono)
            } catch {
                // A full disk. What was written so far is kept.
                return
            }
            work.frames += AVAudioFramePosition(mono.frameLength)
            work.feed?.append(mono)
            output.yield(
                Sound(level: Self.level(of: mono), length: Double(work.frames) / file.processingFormat.sampleRate)
            )
        }
    }

    func close() {
        work.withLock { work in
            work.file?.close()
            work = Work()
        }
        output.finish()
    }

    /// The input's format changes when headphones are plugged in, but a file has only one.
    private static func convert(
        _ buffer: AVAudioPCMBuffer,
        for file: AVAudioFile,
        with converter: inout AVAudioConverter?
    ) -> AVAudioPCMBuffer? {
        let format = file.processingFormat
        if buffer.format == format { return buffer }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 16
        guard let converter, let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            return nil
        }
        nonisolated(unsafe) var next: AVAudioPCMBuffer? = buffer
        converter.convert(to: converted, error: nil) { _, status in
            defer { next = nil }
            status.pointee = next == nil ? .noDataNow : .haveData
            return next
        }
        return converted
    }

    /// Ordinary speech lands between 0.3 and 0.9.
    private static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
        let decibels = 10 * log10(Double(sum) / Double(buffer.frameLength) + 1e-10)
        return min(1, max(0, (decibels + 52) / 40))
    }
}
