import Foundation
import Observation

/// Which library is open, and who is signed in. Signing in or out swaps the library; it never deletes one.
@MainActor @Observable public final class Session {
    public private(set) var library: Library
    public private(set) var account: Account?
    /// Nothing while signed out.
    public private(set) var sync: SyncEngine?
    public private(set) var memos: MemoPipeline
    /// Called when a recording is ready, needs the person, or was paused.
    @ObservationIgnored public var onMemoStop: (UUID) -> Void = { _ in } {
        didSet { memos.onStop = onMemoStop }
    }
    public private(set) var api: API
    /// Whether the person lets our server write recipes from their words. Kept by the app.
    public var sendsWords = false {
        didSet { if sendsWords, !oldValue { memos.resumePaused() } }
    }
    /// Whether it may also look at pictures from videos in which nobody says how the dish is made. Asked separately.
    public var sendsPictures = false {
        didSet { if sendsPictures, !oldValue { memos.resumePaused() } }
    }

    /// Libraries that were open before. Screens on their way out may still read from them, which crashes once they are gone.
    @ObservationIgnored private var closed: [Library] = []

    private let root: URL
    private let models: MemoPipeline.Models
    private let keychain: AccountKeychain

    public convenience init(server: URL, models: MemoPipeline.Models = .onDevice) throws {
        let root = URL.applicationSupportDirectory.appending(path: "Libraries")
        try self.init(server: server, root: root, models: models, keychain: AccountKeychain())
    }

    init(server: URL, root: URL, models: MemoPipeline.Models, keychain: AccountKeychain) throws {
        self.root = root
        self.models = models
        self.keychain = keychain
        let account = keychain.load()
        self.account = account
        let api = API(baseURL: server, account: account)
        self.api = api
        let library = try Self.open(account, in: root)
        self.library = library
        memos = MemoPipeline(library: library, models: models)
        sync = account.map { _ in SyncEngine(library: library, api: api) }
        try library.eraseOldDeletions()
        memos.server = { [weak self] in self?.serverWriter }
        memos.looker = { [weak self] in self?.serverLooker }
    }

    private var serverWriter: MemoPipeline.ServerWriter? {
        guard sendsWords, account != nil, sync?.state != .signedOut else { return nil }
        return { [api] in try await api.write($0) }
    }

    private var serverLooker: MemoPipeline.Looker? {
        guard sendsPictures, account != nil, sync?.state != .signedOut else { return nil }
        return { [api] in try await api.look(at: $0, with: $1) }
    }

    private static func open(_ account: Account?, in root: URL) throws -> Library {
        let name = account?.userID.uuidString.lowercased() ?? "signed-out"
        return try Library(folder: root.appending(path: name), accountID: account?.userID.uuidString.lowercased())
    }

    /// Continues interrupted recordings and syncs. Call at launch and when another library opens.
    public func resume() {
        memos.resume()
        sync?.schedule()
    }

    // MARK: - Signing in and out

    public func signIn(identityToken: String, nonce: String, authorizationCode: String, name: String?) async throws {
        try await finishSignIn(
            api.signIn(identityToken: identityToken, nonce: nonce, authorizationCode: authorizationCode),
            suggestedName: name
        )
    }

    public func signInForDevelopment(name: String) async throws {
        try await finishSignIn(api.signInForDevelopment(name: name), suggestedName: nil)
    }

    private func finishSignIn(_ account: Account, suggestedName: String?) throws {
        let previous = library
        let next = try Self.open(account, in: root)
        var account = account
        // Apple gives the name only the first time, and it may be asked for much later, when something is published.
        account.suggestedName = suggestedName
        // Recipes made before signing in come along. The sign-in screen says so.
        if self.account == nil { try next.absorb(previous) }
        try keychain.save(account)
        show(next, account: account)
        sync?.schedule()
    }

    /// Unsent changes stay in this account's library and are sent after signing in again.
    public func signOut() async throws {
        await api.signOut()
        keychain.delete()
        show(try Self.open(nil, in: root), account: nil)
    }

    /// Erases the account on the server. Recipes, meals and recordings stay on this iPhone.
    public func deleteAccount() async throws {
        try await api.deleteAccount()
        let old = library
        sync?.stop()
        keychain.delete()
        let local = try Self.open(nil, in: root)
        try local.absorb(old)
        show(local, account: nil)
    }

    private func show(_ library: Library, account: Account?) {
        sync?.stop()
        // The new library has the recordings too, and continues them.
        memos.stop()
        closed.append(self.library)
        self.account = account
        self.library = library
        memos = MemoPipeline(library: library, models: models)
        memos.onStop = onMemoStop
        memos.server = { [weak self] in self?.serverWriter }
        memos.looker = { [weak self] in self?.serverLooker }
        if account == nil {
            sync = nil
            api = API(baseURL: api.baseURL, account: nil)
        } else {
            sync = SyncEngine(library: library, api: api)
        }
    }

    public func saveProfile(name: String, handle: String) async throws {
        let reply = try await api.saveProfile(name: name, handle: handle)
        guard var account else { return }
        account.name = reply.name
        account.handle = reply.handle
        account.suggestedName = nil
        try keychain.save(account)
        self.account = account
    }

    // MARK: - Photos

    /// A meal's photo, from this phone or fetched once from the server.
    public func photo(_ id: UUID, _ size: Library.PhotoSize) async -> Data? {
        let file = library.photoURL(id, size)
        if let data = await Self.read(file) { return data }
        guard account != nil else { return nil }
        let plate = library.plate(withPhoto: id)?.id
        let loaded =
            if let plate { try? await api.platePhoto(plate, size) } else {
                try? await api.data("/v1/photos/\(id)/\(size.rawValue)")
            }
        guard let data = loaded else { return nil }
        // Somebody at home stopped showing it while it loaded.
        guard plate == nil || library.plate(withPhoto: id) != nil else { return nil }
        // Only a copy: if it can't be stored it is fetched again.
        try? data.write(to: file, options: .atomic)
        return data
    }

    @concurrent private static func read(_ file: URL) async -> Data? { try? Data(contentsOf: file) }
}
