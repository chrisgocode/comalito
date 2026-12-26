import AVFAudio
import CoreMedia
import Foundation
import Speech

/// Turns speech into words with Apple's on-device models. Nothing leaves the phone.
///
/// English and Spanish listen side by side, and the one that is surer of what it heard wins,
/// so nobody has to pick a language before talking.
public enum Transcriber {
    public enum Failure: Error {
        /// This phone has no speech model for these languages, or it couldn't be downloaded yet.
        case unavailable
    }

    /// Downloads the speech models if they are missing. Safe to call at every launch.
    public static func prepare() async throws {
        _ = try await recognizers(live: false)
    }

    /// Transcribes a recording from disk.
    public static func transcribe(_ url: URL) async throws -> Transcript {
        let recognizers = try await recognizers(live: false)
        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: recognizers.map(\.module))
        try await analyzer.setContext(kitchenWords)
        return try await withThrowingTaskGroup(of: Hearing.self) { group in
            for recognizer in recognizers {
                group.addTask {
                    var hearing = Hearing(language: recognizer.language)
                    for try await part in recognizer.parts() { hearing.add(part) }
                    return hearing
                }
            }
            if let end = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            var hearings: [Hearing] = []
            for try await hearing in group { hearings.append(hearing) }
            return Hearing.best(of: hearings)
        }
    }

    static var kitchenWords: AnalysisContext {
        let context = AnalysisContext()
        context.contextualStrings[.general] = [
            "comal", "molcajete", "masa", "masa harina", "epazote", "cilantro", "tomatillo", "nopales",
            "chile guajillo",
            "chile ancho", "chile de árbol", "arroz con pollo", "queso fresco", "sazón", "tablespoon", "teaspoon",
        ]
        return context
    }

    /// One recognizer per language this phone can understand, downloading what is missing.
    static func recognizers(live: Bool) async throws -> [Recognizer] {
        var ready: [Recognizer] = []
        for language in ["en", "es"] {
            guard let recognizer = await Recognizer(language: language, live: live) else { continue }
            do {
                if let request = try await AssetInventory.assetInstallationRequest(supporting: [recognizer.module]) {
                    try await request.downloadAndInstall()
                }
                ready.append(recognizer)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Offline with only one language installed: use that one.
                continue
            }
        }
        guard !ready.isEmpty else { throw Failure.unavailable }
        return ready
    }
}

/// `SpeechTranscriber` where the phone supports it, and the older dictation model elsewhere.
struct Recognizer: Sendable {
    struct Part: Sendable {
        var words: [Transcript.Word]
        var confidence: Double
        /// Later parts replace this one until it is final.
        var isFinal: Bool
    }

    private enum Engine: Sendable {
        case speech(SpeechTranscriber)
        case dictation(DictationTranscriber)
    }

    let language: String
    private let engine: Engine

    init?(language: String, live: Bool) async {
        self.language = language
        let locale = Self.locale(for: language)
        if SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        {
            engine = .speech(
                SpeechTranscriber(
                    locale: supported,
                    transcriptionOptions: [],
                    reportingOptions: live ? [.volatileResults, .fastResults] : [],
                    attributeOptions: [.audioTimeRange, .transcriptionConfidence]
                )
            )
        } else if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            engine = .dictation(
                DictationTranscriber(
                    locale: supported,
                    contentHints: [],
                    transcriptionOptions: [.punctuation],
                    reportingOptions: live ? [.volatileResults] : [],
                    attributeOptions: [.audioTimeRange, .transcriptionConfidence]
                )
            )
        } else {
            return nil
        }
    }

    var module: any SpeechModule {
        switch engine {
        case .speech(let module): module
        case .dictation(let module): module
        }
    }

    func parts() -> AsyncThrowingStream<Part, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    switch engine {
                    case .speech(let module):
                        for try await result in module.results {
                            continuation.yield(Self.part(result.text, at: result.range, isFinal: result.isFinal))
                        }
                    case .dictation(let module):
                        for try await result in module.results {
                            continuation.yield(Self.part(result.text, at: result.range, isFinal: result.isFinal))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func part(_ text: AttributedString, at range: CMTimeRange, isFinal: Bool) -> Part {
        var words: [Transcript.Word] = []
        var confidence = 0.0
        var letters = 0
        for run in text.runs {
            let start = (run.audioTimeRange?.start ?? range.start).seconds
            let piece = String(text[run.range].characters)
            for word in piece.split(whereSeparator: \.isWhitespace) { words.append(.init(String(word), at: start)) }
            confidence += (run.transcriptionConfidence ?? 0.5) * Double(piece.count)
            letters += piece.count
        }
        return Part(words: words, confidence: letters == 0 ? 0 : confidence / Double(letters), isFinal: isFinal)
    }

    /// The person's own regional variant if they have one, so "es" on a phone set to Spanish (Mexico) is Mexican Spanish.
    private static func locale(for language: String) -> Locale {
        let preferred = Locale.preferredLanguages.map(Locale.init(identifier:))
        if let match = preferred.first(where: { $0.language.languageCode?.identifier == language }) { return match }
        return Locale(identifier: language == "es" ? "es-MX" : "en-US")
    }
}

/// Everything one language's recognizer has heard so far.
struct Hearing: Sendable {
    let language: String
    private(set) var words: [Transcript.Word] = []
    /// The latest guess at what is being said right now.
    private(set) var pending: [Transcript.Word] = []
    private var weightedConfidence = 0.0

    init(language: String) { self.language = language }

    mutating func add(_ part: Recognizer.Part) {
        guard part.isFinal else {
            pending = part.words
            return
        }
        pending = []
        words += part.words
        weightedConfidence += part.confidence * Double(part.words.count)
    }

    private var confidence: Double { words.isEmpty ? 0 : weightedConfidence / Double(words.count) }

    static func best(of hearings: [Hearing]) -> Transcript {
        let best = hearings.max { $0.confidence < $1.confidence }
        return Transcript(words: best.map { $0.words + $0.pending } ?? [], language: best?.language ?? "en")
    }
}
