import AuthenticationServices
import ComalitoKit
import CryptoKit
import SwiftUI

/// Sign in with Apple, then a name and handle if others are about to see one.
struct SignInView: View {
    var request: AppModel.SignIn

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if case .betterRecipes = request.reason {
            offer
        } else if model.isSignedIn {
            NavigationStack { ProfileEditor { Task { await model.continueSignIn() } } }
        } else {
            signIn
        }
    }

    private var signIn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).type(.screenTitle).accessibilityAddTraits(.isHeader)
                Text(detail).type(.body).foregroundStyle(Color.secondaryInk)
                Text(
                    "You don’t need an account to talk, cook or keep recipes. The recipes on this iPhone move into your account."
                )
                .type(.body).foregroundStyle(Color.secondaryInk)
                VStack(spacing: 4) {
                    AppleSignIn { await model.continueSignIn() }
                    Button("Not now") { dismiss() }.type(.button).frame(minHeight: 48)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
            }
            .foregroundStyle(Color.ink)
            .padding(Space.margin)
            .padding(.top, 14)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.ground)
        .presentationDetents([.medium, .large])
    }

    /// Agreeing to the server, for people who said no or weren't asked before.
    private var offer: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ServerOffer(title: "Better recipes from your stories")
                VStack(spacing: 4) {
                    if model.isSignedIn {
                        Button("Use Comal’s server") { Task { await model.continueSignIn() } }.buttonStyle(.primary)
                    } else {
                        AppleSignIn { await model.continueSignIn() }
                    }
                    Button("Not now") { dismiss() }.type(.button).frame(minHeight: 48)
                }
                .frame(maxWidth: .infinity)
            }
            .foregroundStyle(Color.ink)
            .padding(Space.margin)
            .padding(.top, 14)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.ground)
    }

    private var title: LocalizedStringKey {
        switch request.reason {
        case .publish: "Sign in to publish"
        case .follow(let name): "Sign in to follow \(name)"
        case .makeItMine: "Sign in to make it yours"
        case .sendWords: "Sign in to send the words"
        case .sendPictures: "Sign in to send the pictures"
        case .kitchen: "Sign in to share your kitchen"
        case .showMeal: "Sign in to show your meals"
        case .reply: "Sign in to reply"
        case .friends, .betterRecipes: "Sign in to Comal"
        }
    }

    private var detail: LocalizedStringKey {
        switch request.reason {
        case .publish: "You choose the name and @handle people see on this recipe."
        case .sendWords, .sendPictures: "The server writes a recipe only for people it knows, so nobody can misuse it."
        case .kitchen: "A shared week and grocery list need a place where everyone at home can reach them."
        default: "Your recipes stay yours, and the same on all your devices."
        }
    }
}

/// The system's button, and signing in with it.
struct AppleSignIn: View {
    /// On the iron, which is dark in both appearances.
    var isOnIron = false
    /// Runs once signed in.
    var done: () async -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @State private var nonce = Self.makeNonce()
    @State private var isWorking = false
    @State private var problem: LocalizedStringKey?

    var body: some View {
        VStack(spacing: 4) {
            if let problem {
                Text(problem).type(.supporting).foregroundStyle(isOnIron ? Color.onIron : Color.destructive)
                    .multilineTextAlignment(.center).padding(.bottom, 4)
            }
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.fullName]
                request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
            } onCompletion: { result in
                finish(result)
            }
            .signInWithAppleButtonStyle(isOnIron || colorScheme == .dark ? .white : .black)
            .id(colorScheme)
            .frame(height: 54)
            .clipShape(.capsule)
            #if DEBUG && targetEnvironment(simulator)
                Button("Use a test account") {
                    // Launching with `-testAccount Beto` signs in as someone else.
                    let name = UserDefaults.standard.string(forKey: "testAccount") ?? "Elena"
                    run { try await model.session.signInForDevelopment(name: name) }
                }
                .type(.button).frame(minHeight: 44)
            #endif
        }
        .disabled(isWorking)
        .overlay { if isWorking { ProgressView() } }
    }

    private static func makeNonce() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).map { String(format: "%02x", $0) }.joined() }
    }

    private func finish(_ result: Result<ASAuthorization, any Error>) {
        switch result {
        case .failure(let error):
            // Closing Apple's sheet is an answer, not a problem.
            if (error as? ASAuthorizationError)?.code != .canceled {
                problem = "Apple couldn’t sign you in. Try again."
            }
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }),
                let code = credential.authorizationCode.flatMap({ String(data: $0, encoding: .utf8) })
            else { return problem = "Apple couldn’t sign you in. Try again." }
            let name = credential.fullName?.formatted(.name(style: .long)).nonEmptyTitle
            let nonce = nonce
            run {
                try await model.session.signIn(identityToken: token, nonce: nonce, authorizationCode: code, name: name)
            }
        }
    }

    private func run(_ signIn: @escaping () async throws -> Void) {
        isWorking = true
        problem = nil
        Task {
            do {
                try await signIn()
                model.libraryChanged()
                await done()
            } catch {
                problem = "Comal couldn’t sign you in. Check your connection and try again."
                nonce = Self.makeNonce()
            }
            isWorking = false
        }
    }
}

/// The name and handle people see on public recipes.
struct ProfileEditor: View {
    var done: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var handle = ""
    @State private var problem: LocalizedStringKey?
    @State private var isSaving = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("How should people know you?").type(.screenTitle).accessibilityAddTraits(.isHeader)
                Text("Anyone can find you by these. They show on what you share and what you say.")
                    .type(.body).foregroundStyle(Color.secondaryInk)
                field("Name") { TextField("Name", text: $name, prompt: .hint("Name")).textContentType(.name) }
                field("Handle") {
                    HStack(spacing: 1) {
                        Text(verbatim: "@").foregroundStyle(Color.secondaryInk)
                        TextField("handle", text: $handle, prompt: .hint("handle"))
                            .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.username)
                    }
                }
                Text("3 to 20 letters, numbers or underscores.").type(.supporting).foregroundStyle(Color.secondaryInk)
                if let problem { Text(problem).type(.body).foregroundStyle(Color.destructive) }
            }
            .foregroundStyle(Color.ink)
            .tint(Color.live)
            .padding(Space.margin)
        }
        .background(Color.ground)
        .safeAreaBar(edge: .bottom) {
            Button(action: save) { if isSaving { ProgressView().tint(Color.onAction) } else { Text("Save") } }
                .buttonStyle(.primary).disabled(isSaving || !isValid).padding(.horizontal, Space.margin).padding(
                    .bottom,
                    4
                )
        }
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        .onAppear {
            name = model.session.account?.name ?? model.session.account?.suggestedName ?? ""
            handle = model.session.account?.handle ?? suggestedHandle
        }
        .onChange(of: handle) { _, new in handle = Self.clean(new) }
    }

    private var isValid: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && handle.count >= 3 }

    private var suggestedHandle: String { Self.clean(name.replacing(" ", with: "")) }

    private static func clean(_ text: String) -> String {
        let plain = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .init(identifier: "en"))
            .lowercased()
        return String(plain.filter { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "_" }.prefix(20))
    }

    private func field(_ title: LocalizedStringKey, @ViewBuilder field: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).type(.supporting).foregroundStyle(Color.secondaryInk)
            field().type(.body).padding(12).background(Color.fill, in: .rect(cornerRadius: 10))
        }
    }

    private func save() {
        isSaving = true
        problem = nil
        Task {
            defer { isSaving = false }
            do {
                try await model.session.saveProfile(name: name, handle: handle)
                done()
            } catch let error as ServerError where error.code == "handle_taken" {
                problem = "Someone already has that handle. Try another."
            } catch let error as ServerError where error.status == 422 {
                problem = "That name or handle can’t be used. Try another."
            } catch {
                problem = "Couldn’t save. Check your connection and try again."
            }
        }
    }
}
