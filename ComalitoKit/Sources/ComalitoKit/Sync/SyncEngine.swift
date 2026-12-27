import Foundation
import Network
import Observation

/// Keeps one library and the server in step. Sends first, then reads, and tries again later when it can't.
@MainActor @Observable public final class SyncEngine {
    public enum State: Hashable, Sendable {
        case idle, syncing, offline
        /// The server ended this session. Nothing is lost; signing in again continues.
        case signedOut
    }

    public private(set) var state = State.idle
    public private(set) var lastSynced: Date?
    /// The household this person was in until somebody removed them, to say so once.
    public var removedFrom: String?

    private let library: Library
    private let api: API
    private let uploads: PhotoUploads
    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var isAskedAgain = false
    @ObservationIgnored private var failures = 0
    /// When somebody at home last changed something.
    @ObservationIgnored private(set) var lastHomeNews: Date?
    @ObservationIgnored private var isLeaving = false
    @ObservationIgnored private var isCheckingBack = false
    @ObservationIgnored private let network = NWPathMonitor()

    public init(library: Library, api: API) {
        self.library = library
        self.api = api
        uploads = PhotoUploads(library: library, api: api)
        library.onChange = { [weak self] in self?.schedule() }
        network.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.schedule() }
        }
        network.start(queue: .main)
    }

    /// Stops for good, before signing out.
    public func stop() {
        library.onChange = nil
        network.cancel()
        retry?.cancel()
        run?.cancel()
        uploads.stop()
    }

    /// Syncs soon. Edits made close together go in one trip.
    public func schedule() {
        guard state != .signedOut else { return }
        retry?.cancel()
        retry = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { await sync() }
        }
    }

    /// Syncs now and waits for the result. Calls made meanwhile share the run, plus one more after it.
    public func sync() async {
        if let run {
            isAskedAgain = true
            await run.value
            return
        }
        let task = Task {
            repeat {
                isAskedAgain = false
                await syncOnce()
            } while isAskedAgain && state == .idle && !Task.isCancelled
        }
        run = task
        await task.value
        run = nil
    }

    private func syncOnce() async {
        state = .syncing
        do {
            try library.startOverIfAppWasUpdated()
            try await push()
            try await pull()
            try await pullHome()
            try library.settleRecipes()
            await uploads.start()
            failures = 0
            state = .idle
            lastSynced = .now
            if library.isWaitingForMealChecks { checkBackSoon() }
        } catch let error as ServerError where error.status == 401 {
            state = .signedOut
        } catch is CancellationError {
            state = .idle
        } catch {
            state = .offline
            failures += 1
            tryAgainLater()
        }
    }

    /// Waits 5 seconds, then 10, up to 10 minutes, a little random so phones don't all return at once.
    private func tryAgainLater() {
        let delay = min(5 * pow(2, Double(failures - 1)), 600) * .random(in: 0.8...1.2)
        retry?.cancel()
        retry = Task {
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { await sync() }
        }
    }

    private func push() async throws {
        while true {
            let batch = library.nextBatch()
            guard !batch.ids.isEmpty else { return }
            // Each payload is already JSON. Joining them keeps exactly what was saved with the change.
            var body = Data(#"{"changes":["#.utf8)
            body.append(contentsOf: batch.payloads.joined(separator: Data(",".utf8)))
            body.append(contentsOf: Data("]}".utf8))
            let reply: Wire.PushReply = try await api.call("POST", "/v1/sync/push", body: body)
            // A restored server needs everything again, so its answers to this batch don't matter.
            if try library.adopt(epoch: reply.epoch) { continue }
            let answered = Set(reply.results.map(\.id))
            guard batch.ids.allSatisfy(answered.contains) else {
                throw ServerError(status: 502, code: "incomplete_reply")
            }
            try library.record(reply.results)
        }
    }

    private func pull() async throws {
        while true {
            let page: Wire.PullReply = try await api.get("/v1/sync/pull", ["after": String(library.cursor)])
            if try library.adopt(epoch: page.epoch) {
                isAskedAgain = true
                continue
            }
            try library.apply(page)
            guard page.more else { return }
        }
    }

    // MARK: - Home

    private func pullHome() async throws {
        while true {
            var query: [String: String] = [:]
            if let home = library.household {
                query = ["household": home.id.uuidString.lowercased(), "after": String(home.cursor)]
            }
            let page: Wire.HomeReply = try await api.get("/v1/household/pull", query)
            if !page.items.isEmpty { lastHomeNews = .now }
            if page.household == nil, let home = library.household {
                // Their copies are in their own stream by now. They come first, so nothing disappears in between.
                let name = home.name
                try await pull()
                try library.settleHome()
                try library.leaveHome()
                if !isLeaving { removedFrom = name }
                return
            }
            try library.apply(page)
            guard page.more else { break }
        }
        try library.settleHome()
    }

    /// One quick question, without everything else a sync does. Full syncs go first.
    func lookHome() async {
        guard state == .idle, run == nil, library.household != nil, library.people.count > 1 else { return }
        guard library.nextBatch(limit: 1).ids.isEmpty else { return await sync() }
        do {
            try await pullHome()
            try library.settleRecipes()
        } catch {
            // The next look, or the next sync, tries again and says so if it can't.
        }
    }

    func changeHome(_ change: (API) async throws -> Void) async throws {
        await sync()
        isLeaving = true
        defer { isLeaving = false }
        try await change(api)
        await sync()
    }

    // MARK: - Publishing

    public enum PublishFailure: Error {
        case needsProfile
        /// The recipe or its photo hasn't reached the server yet.
        case notSynced
    }

    /// Sends one exact version to be checked. The recipe and its photo have to be on the server first.
    public func publish(_ recipe: RecipeRecord, meal: MealRecord?) async throws {
        let id = recipe.id
        let photo = meal?.photoID
        await sync()
        if let photo { try await uploads.finish(photo) }
        do {
            try await api.publish(
                id,
                version: recipe.versionID,
                photo: photo,
                crop: photo == nil ? nil : meal?.crop,
                changes: library.changes(in: recipe).map { PublicChange($0) }
            )
        } catch let error as ServerError where error.code == "profile_needed" {
            throw PublishFailure.needsProfile
        } catch let error as ServerError where error.status == 409 {
            throw PublishFailure.notSynced
        }
        try library.setPublication("checking", for: id)
        checkBackSoon()
    }

    public func unpublish(_ recipe: RecipeRecord) async throws {
        try await api.unpublish(recipe.id)
        try library.setPublication("private", for: recipe.id)
        schedule()
    }

    /// The check usually takes a few seconds, so look for its answer while the person is still here.
    private func checkBackSoon() {
        guard !isCheckingBack else { return }
        isCheckingBack = true
        Task {
            for delay in [3, 6, 12, 30] {
                try? await Task.sleep(for: .seconds(delay))
                await sync()
            }
            isCheckingBack = false
        }
    }
}
