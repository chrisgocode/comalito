import Foundation
import Observation

/// Takes recordings from sound to a draft, one saved stage at a time: recorded, transcribed, drafted, reviewed.
/// Whatever stops it, the next launch carries on from the last stage.
@MainActor @Observable public final class MemoPipeline {
    /// The two models. The simulator has neither, so debug builds there pass in samples.
    public struct Models: Sendable {
        var transcribe: @Sendable (URL) async throws -> Transcript
        var write: @Sendable (Transcript) -> AsyncThrowingStream<RecipeDraft, any Error>

        public init(
            transcribe: @escaping @Sendable (URL) async throws -> Transcript,
            write: @escaping @Sendable (Transcript) -> AsyncThrowingStream<RecipeDraft, any Error>
        ) {
            self.transcribe = transcribe
            self.write = write
        }

        public static let onDevice = Models(transcribe: Transcriber.transcribe, write: RecipeWriter.write)
    }

    /// Drafts as they are being written, by memo. The finished one is saved in the memo.
    public private(set) var writing: [UUID: RecipeDraft] = [:]

    private let library: Library
    private let models: Models
    @ObservationIgnored private var runs: [UUID: Task<Void, Never>] = [:]

    public init(library: Library, models: Models = .onDevice) {
        self.library = library
        self.models = models
    }

    /// Continues everything that was interrupted. Call at launch.
    public func resume() {
        for memo in library.openMemos() where memo.stage != .drafted { process(memo.id) }
    }

    /// Starts or continues one recording. Does nothing if it is already running.
    public func process(_ id: UUID) {
        guard runs[id] == nil else { return }
        runs[id] = Task {
            await run(id)
            runs[id] = nil
            writing[id] = nil
        }
    }

    /// Forgets a recording and stops working on it.
    public func discard(_ id: UUID) throws {
        runs[id]?.cancel()
        runs[id] = nil
        writing[id] = nil
        try library.deleteMemo(id)
    }

    private func run(_ id: UUID) async {
        guard let memo = library.memo(id) else { return }
        if memo.stage == .recorded {
            do {
                let transcript = try await models.transcribe(library.memoURL(id))
                guard !Task.isCancelled else { return }
                try library.updateMemo(id) {
                    $0.transcript = transcript
                    $0.stage = .transcribed
                    $0.problem = transcript.words.isEmpty ? .nothingHeard : nil
                }
            } catch {
                set(.waitingForSpeechModel, on: id)
                return
            }
        }
        guard let transcript = library.memo(id)?.transcript, !transcript.words.isEmpty else { return }
        await write(transcript, for: id)
    }

    private func write(_ transcript: Transcript, for id: UUID) async {
        guard library.memo(id)?.stage == .transcribed else { return }
        set(nil, on: id)
        do {
            var last: RecipeDraft?
            for try await draft in models.write(transcript) {
                writing[id] = draft
                last = draft
            }
            guard !Task.isCancelled, let last else { return }
            finish(id, with: last)
        } catch is CancellationError {
            return
        } catch {
            set(.cannotWrite, on: id)
        }
    }

    private func finish(_ id: UUID, with draft: RecipeDraft) {
        // Not saving leaves the memo at the stage before, which the next launch repeats.
        try? library.updateMemo(id) {
            $0.draft = draft
            $0.problem = draft.isEmpty ? .nothingHeard : nil
            if !draft.isEmpty { $0.stage = .drafted }
        }
    }

    private func set(_ problem: MemoRecord.Problem?, on id: UUID) {
        try? library.updateMemo(id) { $0.problem = problem }
    }

    /// Lets our server write the recipe. Only after the person has seen the words and agreed to send them.
    public func sendWords(of id: UUID, using api: API) async throws {
        guard let transcript = library.memo(id)?.transcript else { return }
        let words = RecipeWriter.wordsToSend(transcript)
        let written = try await api.draft(words, language: transcript.language)
        finish(id, with: RecipeWriter.check(written, against: transcript))
    }

    /// Opens an empty draft, for writing it by hand beside the words.
    public func writeByHand(_ id: UUID) throws {
        try library.updateMemo(id) {
            $0.draft = RecipeDraft(content: RecipeContent(), isByHand: true)
            $0.problem = nil
            $0.stage = .drafted
        }
    }
}
