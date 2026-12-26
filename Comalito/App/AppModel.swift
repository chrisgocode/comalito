import ComalitoKit
import Observation
import SwiftUI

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
    let player = Player()

    var section = Section.recipes
    var recipePath = NavigationPath()
    var talk: Talk?
    /// The recording open in the recording flow.
    var openMemo: UUID?
    var signIn: SignIn?
    var cooking: Cooking?
    var isImporting = false
    /// A recipe opened from a link.
    var linkedRecipe: LinkedRecipe?
    var problem: LocalizedStringKey?

    struct LinkedRecipe: Identifiable { var id: UUID }

    var library: Library { session.library }

    init(session: Session) { self.session = session }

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
        let account = session.account
        if let account, session.sync?.state != .signedOut, !needsProfile || account.hasProfile {
            Task { await action() }
        } else {
            signIn = SignIn(reason: reason, needsProfile: needsProfile, then: action)
        }
    }

    /// Continues after Apple's sheet, and again after a name was chosen if one is needed.
    func continueSignIn() async {
        guard let request = signIn, let account = session.account else { return }
        guard !request.needsProfile || account.hasProfile else { return }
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
        timers.stopAll { library.recipe($0) == nil }
        session.resume()
    }

    /// Sheets and full screens that are open, innermost last. Only the innermost can present something.
    var messageHosts: [UUID] = []

    /// Opens `/r/<recipe>` links and audio files sent from other apps.
    func open(_ url: URL) {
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
                try await library.addMemo(id, from: url)
                session.memos.process(id)
                isImporting = false
                talk = .memo(id)
            } catch {
                problem = "Comalito couldn’t read that recording."
            }
        }
    }
}
