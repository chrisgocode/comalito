import ComalitoKit
import Observation
import SwiftUI
import UIKit

/// What the whole app shares: the session, what is on top, and what to do after signing in.
@Observable final class AppModel {
    enum Section: Hashable { case recipes, meals, friends, search }

    /// The recording flow, new or continued.
    enum Talk: Identifiable {
        case new
        case memo(UUID)

        var id: String {
            switch self {
            case .new: "new"
            case .memo(let id): id.uuidString
            }
        }
    }

    /// Asked for only when something needs an account. The heading says what, and `then` finishes it.
    struct SignIn: Identifiable {
        enum Reason {
            case publish, follow(String), makeItMine, friends, sendWords
            /// Let the server write recipes from now on. Also shown to people with an account.
            case betterRecipes
        }

        let id = UUID()
        var reason: Reason
        var needsProfile = false
        var then: () async -> Void = {}
    }

    struct Cooking: Identifiable, Hashable {
        var recipeID: UUID
        var step: Int?
        /// Amounts are shown for this many people.
        var servings: Int?
        var id: UUID { recipeID }
    }

    let session: Session
    let timers = CookTimers()
    let work: RecipeWork
    let player = Player()

    var section = Section.recipes
    var recipePath = NavigationPath()
    var talk: Talk?
    /// The recording open in the recording flow.
    var openMemo: UUID? {
        didSet { if let openMemo { Notices.clear(openMemo) } }
    }
    var signIn: SignIn?
    var cooking: Cooking?
    var isImporting = false
    /// A recipe opened from a link.
    var linkedRecipe: LinkedRecipe?
    var problem: LocalizedStringKey?

    /// The first screen, until it was answered once.
    private(set) var isWelcoming = !UserDefaults.standard.bool(forKey: "welcomed")
    /// Whether the server writes recipes from people's words. Off until they agree.
    var sendsWords = UserDefaults.standard.bool(forKey: "sendsWords") {
        didSet {
            UserDefaults.standard.set(sendsWords, forKey: "sendsWords")
            session.sendsWords = sendsWords
        }
    }
    /// The server really does it: they agreed and are signed in.
    var usesServer: Bool { sendsWords && isSignedIn }
    var isSignedIn: Bool { session.account != nil && session.sync?.state != .signedOut }

    struct LinkedRecipe: Identifiable { var id: UUID }

    var library: Library { session.library }

    init(session: Session) {
        self.session = session
        work = RecipeWork(session: session)
        session.sendsWords = sendsWords
        session.onMemoStop = { [weak self] in self?.memoStopped($0) }
    }

    /// Leaves the first screen. Agreeing there is asked for on the screen itself.
    func welcomed(sendsWords: Bool) {
        UserDefaults.standard.set(true, forKey: "welcomed")
        self.sendsWords = sendsWords
        isWelcoming = false
    }

    // MARK: - Recordings

    /// Starts or continues a recording's recipe, also while the app is closed.
    func write(_ memo: UUID) {
        session.memos.start(memo)
        work.keepGoing(memo)
    }

    /// Replaces a draft with a new one from the server, after asking for what that needs.
    func writeAgain(_ memo: UUID) {
        let write = { [weak self] () async -> Void in
            guard let self, save({ try self.session.memos.writeAgain(memo) }) else { return }
            work.keepGoing(memo)
        }
        if usesServer { Task { await write() } } else { signIn = SignIn(reason: .betterRecipes, then: write) }
    }

    /// Says so, unless the person is looking at it.
    private func memoStopped(_ id: UUID) {
        guard let memo = library.memo(id) else { return }
        if openMemo == id, UIApplication.shared.applicationState != .background { return }
        Notices.tell(about: memo, isPaused: session.memos.paused.contains(id))
    }

    /// Opens a recording from its notification.
    func openMemo(_ id: UUID) {
        guard unsaved.isEmpty else { return afterEdits = { [weak self] in self?.openMemo(id) } }
        guard library.memo(id) != nil, openMemo != id else { return }
        // Someone is talking. It waits at the top of Recipes.
        if case .new = talk, openMemo == nil { return }
        section = .recipes
        cooking = nil
        isImporting = false
        talk = .memo(id)
    }

    // MARK: - Unsaved changes

    /// Editors with changes nobody saved yet. Opening something from outside the app would close and lose them.
    @ObservationIgnored private var unsaved: Set<UUID> = []
    /// What to open once they are closed. Only the last thing asked for.
    @ObservationIgnored private var afterEdits: (() -> Void)?

    func editsBegan(in editor: UUID) { unsaved.insert(editor) }

    func editorClosed(_ editor: UUID) {
        unsaved.remove(editor)
        guard unsaved.isEmpty, let next = afterEdits else { return }
        afterEdits = nil
        next()
    }

    // MARK: - Shared actions

    /// Runs a save. If it fails, says so and leaves the screen as it is.
    @discardableResult
    func save(_ change: () throws -> Void) -> Bool {
        do {
            try change()
            return true
        } catch {
            problem = "That couldn’t be saved. Your iPhone may be out of space."
            return false
        }
    }

    /// Runs `action` now, or after signing in.
    func signedIn(for reason: SignIn.Reason, needsProfile: Bool = false, _ action: @escaping () async -> Void) {
        if isSignedIn, !needsProfile || session.account?.hasProfile == true {
            Task { await action() }
        } else {
            signIn = SignIn(reason: reason, needsProfile: needsProfile, then: action)
        }
    }

    /// Continues after Apple's sheet, and again after a name was chosen if one is needed.
    func continueSignIn() async {
        guard let request = signIn, let account = session.account else { return }
        guard !request.needsProfile || account.hasProfile else { return }
        if case .betterRecipes = request.reason { sendsWords = true }
        signIn = nil
        await request.then()
    }

    /// Signing in or out opens another library. Nothing on screen may point into the old one.
    func libraryChanged() {
        recipePath = NavigationPath()
        cooking = nil
        linkedRecipe = nil
        talk = talk == nil ? nil : openMemo.map(Talk.memo)
        messageHosts = []
        unsaved = []
        afterEdits = nil
        timers.stopAll { library.recipe($0) == nil }
        session.resume()
    }

    /// Sheets and full screens that are open, innermost last. Only the innermost can present something.
    var messageHosts: [UUID] = []

    /// Opens `/r/<recipe>` links and audio files sent from other apps.
    func open(_ url: URL) {
        guard unsaved.isEmpty else { return afterEdits = { [weak self] in self?.open(url) } }
        if url.isFileURL {
            importMemo(from: url)
        } else if url.pathComponents.count == 3, url.pathComponents[1] == "r",
            let id = UUID(uuidString: url.pathComponents[2])
        {
            linkedRecipe = LinkedRecipe(id: id)
        }
    }

    func importMemo(from url: URL) {
        let id = UUID()
        Task {
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            do {
                try await library.addMemo(id, from: url, name: url.deletingPathExtension().lastPathComponent)
                write(id)
                isImporting = false
                talk = .memo(id)
            } catch {
                problem = "Comal couldn’t read that recording."
            }
        }
    }
}
