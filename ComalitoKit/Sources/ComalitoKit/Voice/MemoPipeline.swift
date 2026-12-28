import Foundation
import Observation

/// Takes recordings from sound to a draft, one saved stage at a time: recorded, transcribed, drafted, reviewed.
/// It belongs to no screen. Whatever stops it, it carries on from the last stage when the app is open again.
@MainActor @Observable public final class MemoPipeline {
    /// The two models. The simulator has neither, so debug builds there pass in samples.
    public struct Models: Sendable {
        /// Gets what the models need, before anyone waits for it.
        var prepare: @Sendable () async -> Void
        var listen: @Sendable (URL) -> AsyncThrowingStream<Transcriber.Listening, any Error>
        var write: @Sendable (Transcript) -> AsyncThrowingStream<RecipeDraft, any Error>
        /// What keeps the writing model from working right now.
        var obstacle: @Sendable () -> RecipeWriter.Failure?
        var open: @Sendable (URL) async throws -> RecipePage
        /// The page that a caption says has the recipe.
        var follow: @Sendable (RecipePage) async -> RecipePage?
        /// What is said and shown in a page's video.
        var watch: @Sendable (RecipePage) async throws -> WatchedVideo
        /// The text in photos.
        var read: @Sendable ([URL]) async throws -> String

        public init(
            prepare: @escaping @Sendable () async -> Void = {},
            listen: @escaping @Sendable (URL) -> AsyncThrowingStream<Transcriber.Listening, any Error>,
            write: @escaping @Sendable (Transcript) -> AsyncThrowingStream<RecipeDraft, any Error>,
            obstacle: @escaping @Sendable () -> RecipeWriter.Failure? = { nil }
        ) {
            open = { try await PageLoader.read($0) }
            follow = { await PageLoader.follow($0) }
            watch = { try await WatchedVideo.watch($0) }
            read = { try await SeenText.read(photos: $0) }
            self.prepare = prepare
            self.listen = listen
            self.write = write
            self.obstacle = obstacle
        }

        public static let onDevice = Models(
            // Without a connection this is tried again at the next launch, and when a recording needs it.
            prepare: { try? await Transcriber.prepare() },
            listen: { url in
                RecipeWriter.warmUp()
                return Transcriber.listen(to: url)
            },
            write: RecipeWriter.write,
            obstacle: { RecipeWriter.obstacle }
        )
    }

    /// What is happening to one recording right now.
    public struct Work: Equatable, Sendable {
        public enum Step: Equatable, Sendable {
            case starting
            /// The languages are coming in, 0 to 1. Only the first time.
            case downloading(Double)
            case listening
            /// A page or a photo.
            case reading
            /// A page's video.
            case watching
            /// Working the recipe out from pictures.
            case looking
            case writing
        }

        public internal(set) var step = Step.starting
        /// The words heard so far.
        public internal(set) var heard: Transcript?
        /// The recipe so far. The finished one is saved in the memo.
        public internal(set) var draft: RecipeDraft?
        /// The recording's length.
        public internal(set) var length: TimeInterval

        /// How far into the recording it has listened.
        public var heardUpTo: TimeInterval { min(length, heard?.words.last?.start ?? 0) }

        public var lines: Int { (draft?.content.ingredients.count ?? 0) + (draft?.content.steps.count ?? 0) }

        /// How much of the whole job is done, 0 to 1. Writing is an estimate: people say about ten words a line.
        public var fraction: Double {
            switch step {
            case .starting: 0
            case .downloading(let part): 0.1 * part
            case .reading: 0.1
            case .watching: 0.2
            case .looking: 0.6
            case .listening: 0.1 + (length > 0 ? 0.2 * heardUpTo / length : 0)
            case .writing: 0.3 + 0.67 * min(1, Double(lines) / Double(max(8, (heard?.words.count ?? 0) / 10)))
            }
        }
    }

    /// Everything being worked on, by memo.
    public private(set) var work: [UUID: Work] = [:]
    /// Stopped by the system or by a busy phone, not by anything in the recording. Continues when the app opens.
    public private(set) var paused: Set<UUID> = []

    /// Called when a recording is ready, needs the person, or was paused. Not when nothing changed.
    @ObservationIgnored public var onStop: (UUID) -> Void = { _ in }

    /// Writes a recipe on our server, from the words only.
    public typealias ServerWriter = (Transcript) async throws -> RecipeDraft

    /// Nothing unless the person is signed in and agreed. It is asked for each recipe, since that can change.
    @ObservationIgnored var server: () -> ServerWriter? = { nil }

    /// Works a recipe out from a video's pictures on our server, with whatever words there are.
    public typealias Looker = ([Data], Transcript) async throws -> RecipeDraft

    /// Nothing unless the person is signed in and agreed to send pictures too.
    @ObservationIgnored var looker: () -> Looker? = { nil }

    private let library: Library
    private let models: Models
    private let retryDelays: [Duration]
    @ObservationIgnored private var runs: [UUID: Run] = [:]

    private struct Run {
        var id = UUID()
        var task: Task<Void, Never>
    }

    public init(
        library: Library,
        models: Models = .onDevice,
        retryDelays: [Duration] = [.seconds(3), .seconds(10), .seconds(25)]
    ) {
        self.library = library
        self.models = models
        self.retryDelays = retryDelays
    }

    // MARK: - Starting and stopping

    /// Continues everything that isn't finished, also what this phone couldn't do before. Call at launch.
    public func resume() {
        Task { [prepare = models.prepare] in await prepare() }
        for memo in library.openMemos()
        where memo.stage != .drafted && memo.problem != .nothingHeard && memo.problem != .cannotOpen {
            process(memo.id)
        }
    }

    /// Continues what was cut off, or waited for a connection or a switch in Settings. Call when the app comes back.
    public func resumePaused() {
        let hasServer = server() != nil
        let canWrite = hasServer || models.obstacle() == nil
        for memo in library.openMemos() where memo.stage != .drafted {
            switch memo.problem {
            case nil: process(memo.id)
            case .appleIntelligenceOff, .waitingForWriter: if canWrite { process(memo.id) }
            case .cannotWrite, .writingFailed: if hasServer { process(memo.id) }
            case .needsPictures: if looker() != nil { process(memo.id) }
            case .waitingForSpeechModel, .nothingHeard, .cannotOpen: break
            }
        }
    }

    /// Starts one recording because the person asked, so they also hear about a problem it had before.
    public func start(_ id: UUID) {
        // The words of this page held no recipe, so writing from them again won't help. The page may, or its video.
        if let memo = library.memo(id), memo.problem == .nothingHeard, memo.draft?.source?.kind == .link {
            try? library.updateMemo(id) {
                $0.stage = .recorded
                $0.transcript = nil
                $0.draft?.source?.page = nil
                $0.draft?.needsPictures = nil
            }
        }
        set(nil, on: id)
        process(id)
    }

    /// Writes a checked or unchecked draft once more, from the same words. The old one is gone.
    public func writeAgain(_ id: UUID) throws {
        try library.updateMemo(id) {
            guard $0.stage == .drafted, $0.transcript != nil else { return }
            $0.draft = .unwritten(recordingName: $0.draft?.recordingName, source: $0.draft?.source)
            $0.stage = .transcribed
        }
        start(id)
    }

    /// Starts or continues one recording. Does nothing if it is already running.
    public func process(_ id: UUID) {
        guard runs[id] == nil, let memo = library.memo(id) else { return }
        paused.remove(id)
        work[id] = Work(heard: memo.transcript, length: memo.duration)
        let runID = UUID()
        let problem = memo.problem
        let task = Task {
            await run(id)
            // Cancelled, and perhaps already started again.
            guard runs[id]?.id == runID else { return }
            forget(id)
            guard let memo = library.memo(id) else { return }
            if memo.stage == .drafted || memo.problem != problem || paused.contains(id) { onStop(id) }
        }
        runs[id] = Run(id: runID, task: task)
    }

    /// Stops before the system stops the app. What was finished is saved.
    public func pause(_ id: UUID) {
        guard runs[id] != nil else { return }
        forget(id)
        paused.insert(id)
        onStop(id)
    }

    /// Stops for good, because another library opens.
    func stop() { for id in runs.keys { forget(id) } }

    /// Forgets a recording and stops working on it.
    public func discard(_ id: UUID) throws {
        forget(id)
        paused.remove(id)
        try library.deleteMemo(id)
    }

    private func forget(_ id: UUID) {
        runs[id]?.task.cancel()
        runs[id] = nil
        work[id] = nil
    }

    // MARK: - Working

    private func run(_ id: UUID) async {
        for delay in retryDelays {
            if await advance(id) { return }
            try? await Task.sleep(for: delay)
            if Task.isCancelled { return }
        }
        if await !advance(id), !Task.isCancelled { paused.insert(id) }
    }

    /// Goes as far as it can. False if it is worth trying again.
    private func advance(_ id: UUID) async -> Bool {
        do {
            if let memo = library.memo(id), memo.stage == .recorded {
                switch memo.draft?.source?.kind {
                case .link, .photo, .words: try await read(id)
                case .video where !memo.hasSound: try await read(id)
                case .video, nil: try await listen(to: id)
                }
            }
            if library.memo(id)?.stage == .transcribed { try await write(id) }
            return true
        } catch  where Task.isCancelled {
            return false
        } catch PageLoader.Failure.unreadable {
            set(.cannotOpen, on: id)
            return true
        } catch Transcriber.Failure.unavailable {
            set(.waitingForSpeechModel, on: id)
            return true
        } catch let failure as RecipeWriter.Failure {
            switch failure {
            case .busy: return false
            case .unavailable: set(.cannotWrite, on: id)
            case .switchedOff: set(.appleIntelligenceOff, on: id)
            case .downloading: set(.waitingForWriter, on: id)
            case .failed: set(.writingFailed, on: id)
            }
            return true
        } catch {
            return false
        }
    }

    private func listen(to id: UUID) async throws {
        for try await news in models.listen(library.memoURL(id)) {
            try Task.checkCancellation()
            switch news {
            case .downloading(let part):
                work[id]?.step = .downloading(part)
            case .heard(let transcript):
                work[id]?.step = .listening
                work[id]?.heard = transcript
            case .done(let spoken):
                var transcript = spoken
                // A cooking video often shows what it doesn't say.
                if let seen = library.memo(id)?.draft?.source?.seen {
                    let shown = Transcript(written: seen)
                    if spoken.words.isEmpty { transcript = shown } else { transcript.words += shown.words }
                }
                work[id]?.heard = transcript
                try library.updateMemo(id) {
                    $0.transcript = transcript
                    $0.stage = .transcribed
                    $0.problem = transcript.words.isEmpty ? .nothingHeard : nil
                }
            }
        }
        try Task.checkCancellation()
    }

    /// Reads a page, photos or shared text. A page that describes its recipe exactly is finished right here.
    private func read(_ id: UUID) async throws {
        guard let source = library.memo(id)?.draft?.source else { return }
        set(nil, on: id)
        work[id]?.step = .reading
        var words = source.seen ?? ""
        switch source.kind {
        case .link:
            guard let url = source.url else { return set(.cannotOpen, on: id) }
            var page = source.page
            if let shared = page {
                // Safari can't pass on what is said in a video. If the page doesn't open here, its caption may still do.
                let isMissingWords =
                    shared.words.count < 80 || (shared.spoken.isEmpty && RecipePage.isVideoSite(shared.url))
                if shared.recipe(from: url) == nil, isMissingWords {
                    page =
                        shared.words.count < 80 ? try await models.open(url) : (try? await models.open(url)) ?? shared
                }
            } else {
                page = try await models.open(url)
            }
            guard let page else { return set(.cannotOpen, on: id) }
            if let content = page.recipe(from: url) { return finish(id, asPublished: content) }
            words = [words, page.words].filter { !$0.isEmpty }.joined(separator: "\n")
            // The cook's own site has the recipe as they wrote it, which no video beats.
            let isTold = page.tellsRecipe
            let there =
                page.leads.isEmpty && (isTold || !page.mentionsBio) ? nil : await models.follow(page)
            try Task.checkCancellation()
            if let there, !page.isAnswered(by: there) {
                try library.updateMemo(id) { $0.draft?.source?.cooksPage = there.address }
            }
            if let there, page.isAnswered(by: there) {
                if let content = there.address.flatMap(there.recipe) { return finish(id, asPublished: content) }
                words += "\n\(there.words)"
            } else if !page.tellsRecipe || !page.tellsSteps, page.video != nil || page.previews != nil {
                work[id]?.step = .watching
                // The caption alone may still do.
                if let watched = try? await models.watch(page) {
                    words += "\n\(watched.words)"
                    try library.keepStills(watched.stills, ofMemo: id)
                }
            }
        case .photo:
            words = try await models.read(library.photoURLs(ofMemo: id))
        case .words, .video: break
        }
        try Task.checkCancellation()
        let transcript = Transcript(written: String(words.prefix(12_000)))
        try library.updateMemo(id) {
            $0.transcript = transcript
            // A handful of words is a joke or a greeting, not a recipe.
            let isTooShort = transcript.words.count < Self.fewestWords
            if isTooShort, library.stills(ofMemo: id).isEmpty {
                $0.problem = .nothingHeard
            } else {
                $0.stage = .transcribed
            }
        }
    }

    private static let fewestWords = 12

    private func write(_ id: UUID) async throws {
        guard let memo = library.memo(id), let transcript = memo.transcript else { return }
        let stills = library.stills(ofMemo: id)
        guard !stills.isEmpty else { return try await write(id, from: transcript).map { finish(id, with: $0) } ?? () }
        set(nil, on: id)
        // The words come first: they are the cook's own.
        let isTooShort = transcript.words.count < Self.fewestWords
        let written =
            isTooShort || memo.draft?.needsPictures == true ? nil : try await write(id, from: transcript)
        if let written, !written.isThin { return finish(id, with: written) }
        try await look(at: stills, of: id, transcript, besides: written)
    }

    private func look(at stills: [Data], of id: UUID, _ transcript: Transcript, besides written: RecipeDraft?)
        async throws
    {
        guard let look = looker() else {
            return try library.updateMemo(id) {
                $0.draft?.needsPictures = true
                $0.problem = .needsPictures
            }
        }
        work[id]?.draft = nil
        work[id]?.step = .looking
        do {
            finish(id, with: try await look(stills, transcript))
        } catch let error as URLError {
            throw error
        } catch {
            try Task.checkCancellation()
            finish(id, with: written ?? RecipeDraft(content: RecipeContent()))
        }
    }

    private func write(_ id: UUID, from transcript: Transcript) async throws -> RecipeDraft? {
        guard !transcript.words.isEmpty else { return nil }
        set(nil, on: id)
        work[id]?.step = .writing
        work[id]?.heard = transcript
        if let draft = try await writeOnServer(transcript) { return draft }
        var last: RecipeDraft?
        for try await draft in models.write(transcript) {
            try Task.checkCancellation()
            work[id]?.draft = draft
            last = draft
        }
        try Task.checkCancellation()
        return last
    }

    /// Nothing if the server isn't allowed or can't do it. Then the phone writes the recipe, which works anywhere.
    private func writeOnServer(_ transcript: Transcript) async throws -> RecipeDraft? {
        guard let write = server() else { return nil }
        for isLastTry in [false, true] {
            do {
                return try await write(transcript)
            } catch {
                try Task.checkCancellation()
                // Only a lost connection is worth a second try. Anything else the server has already tried again.
                guard error is URLError, !isLastTry, let delay = retryDelays.first else { return nil }
                try await Task.sleep(for: delay)
            }
        }
        return nil
    }

    /// Copied from a page, word for word.
    private func finish(_ id: UUID, asPublished content: RecipeContent) {
        var draft = RecipeDraft(content: content)
        draft.isAsPublished = true
        finish(id, with: draft)
    }

    private func finish(_ id: UUID, with draft: RecipeDraft) {
        // Not saving leaves the memo at the stage before, which the next launch repeats.
        try? library.updateMemo(id) {
            var draft = draft
            draft.use(recordingName: $0.draft?.recordingName)
            draft.source = $0.draft?.source
            // A recipe from the cook's own site points there, not to the video that led to it.
            draft.content.link = draft.content.link ?? draft.source?.url?.absoluteString
            draft.explainPictures(language: $0.transcript?.language ?? "en")
            $0.draft = draft
            $0.problem = draft.isEmpty ? .nothingHeard : nil
            if !draft.isEmpty { $0.stage = .drafted }
        }
    }

    private func set(_ problem: MemoRecord.Problem?, on id: UUID) {
        try? library.updateMemo(id) { $0.problem = problem }
    }

    // MARK: - Other ways to a draft

    /// Lets our server write the recipe. Only after the person has seen the words and agreed to send them.
    public func sendWords(of id: UUID, using api: API) async throws {
        guard let transcript = library.memo(id)?.transcript else { return }
        finish(id, with: try await api.write(transcript))
        onStop(id)
    }

    /// Opens an empty draft, for writing it by hand beside the words.
    public func writeByHand(_ id: UUID) throws {
        try library.updateMemo(id) {
            var draft = RecipeDraft(content: RecipeContent(), isByHand: true)
            draft.use(recordingName: $0.draft?.recordingName)
            draft.source = $0.draft?.source
            draft.content.link = draft.source?.url?.absoluteString
            $0.draft = draft
            $0.problem = nil
            $0.stage = .drafted
        }
    }
}
