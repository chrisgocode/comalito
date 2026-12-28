import ComalitoKit
import SwiftUI

/// The first thing anyone sees, once: what Comal does, what an account adds, and what is sent for it.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Everything you cook, in one place").type(.screenTitle).accessibilityAddTraits(.isHeader)
                Point(
                    icon: "microphone",
                    title: "Say it, and it’s written",
                    text: "Tell a recipe in English or Spanish, or ask someone who knows it by heart."
                )
                Point(
                    icon: "link",
                    title: "Save it from anywhere",
                    text: "Share it from another app, paste a link, or photograph a recipe card."
                )
                Point(
                    icon: "cart",
                    title: "Plan the week, shop once",
                    text: "Pick dinners from your own recipes. Comal adds up the groceries."
                )
                VStack(alignment: .leading, spacing: 10) {
                    // Everything that is sent, and who gets it, is said before anyone agrees.
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.isSignedIn ? "What Comal’s server does" : "Why sign in").type(.button)
                        Text(
                            model.isSignedIn
                                ? "It writes your recipes, better than an iPhone can. It gets only the text of a recording, photo, video or page. A language model at Cloudflare turns it into a recipe, and the text isn’t kept."
                                : "Your recipes are safe if you lose your phone, and Comal’s server writes them better than an iPhone can. It gets only the text of a recording, photo, video or page. A language model at Cloudflare turns it into a recipe, and the text isn’t kept."
                        )
                        .type(.supporting).foregroundStyle(Color.secondaryInk)
                    }
                    Text("Not now? Then your iPhone writes them. You can change this in Settings.")
                        .type(.supporting).foregroundStyle(Color.secondaryInk)
                    Button("Privacy") { openURL(model.session.api.baseURL.appending(path: "privacy")) }
                        .type(.supporting).underline().frame(minHeight: 44).contentShape(.rect)
                }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Space.margin)
            .padding(.top, 36)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.ground)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Stove(heat: .low) {
                VStack(spacing: 4) {
                    if model.isSignedIn {
                        Button("Use Comal’s server") { model.welcomed(sendsWords: true) }.buttonStyle(.ironMain)
                    } else {
                        AppleSignIn(isOnIron: true) { model.welcomed(sendsWords: true) }.frame(maxWidth: 250)
                    }
                    Button("Not now") { model.welcomed(sendsWords: false) }
                        .type(.button).frame(minWidth: 120, minHeight: 48).contentShape(.rect)
                }
                .foregroundStyle(Color.onIron)
                .buttonStyle(.plain)
            }
        }
        // A recording shared to Comal before this was answered. It opens afterwards.
        .onOpenURL { model.open($0) }
    }
}

/// What the server does for people, and what it gets for that. Shown wherever they agree to it.
struct ServerOffer: View {
    var title: LocalizedStringKey

    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(title).type(.screenTitle).accessibilityAddTraits(.isHeader)
            Point(
                icon: "text.badge.checkmark",
                title: "Clear recipes from long stories",
                text: model.isSignedIn
                    ? "Comal’s server can write your recipes. It follows a story better than an iPhone can."
                    : "Sign in, and Comal’s server writes your recipes. It follows a story better than an iPhone can."
            )
            Point(
                icon: "waveform",
                title: "It gets your words, not your voice",
                text:
                    "Only the text of a recording, photo, video or page is sent. A language model at Cloudflare turns it into a recipe, and the text isn’t kept."
            )
            Point(
                icon: "iphone",
                title: "Safe if you lose your phone",
                text: "Your recipes and meals are in your account. Nobody else sees them unless you share one."
            )
        }
    }
}

private struct Point: View {
    var icon: String
    var title: LocalizedStringKey
    var text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: icon).font(.title3).frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).type(.button)
                Text(text).type(.body).foregroundStyle(Color.secondaryInk)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
