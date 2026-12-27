import ComalitoKit
import SwiftUI

/// The first thing anyone sees, once: what Comal does, what an account adds, and what is sent for it.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ServerOffer(title: "Say a recipe out loud. Comal writes it down.")
                VStack(alignment: .leading, spacing: 0) {
                    Text("Not now? Then your iPhone writes them by itself. You can change this in Settings.")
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
            point(
                "text.badge.checkmark",
                "Clear recipes from long stories",
                model.isSignedIn
                    ? "Comal’s server can write your recipes. It follows a story better than an iPhone can."
                    : "Sign in, and Comal’s server writes your recipes. It follows a story better than an iPhone can."
            )
            point(
                "waveform",
                "It gets your words, not your voice",
                "Only the text of a recording, photo, video or page is sent. A language model at Cloudflare turns it into a recipe, and the text isn’t kept."
            )
            point(
                "iphone",
                "Safe if you lose your phone",
                "Your recipes and meals are in your account. Nobody else sees them unless you share one."
            )
        }
    }

    private func point(_ icon: String, _ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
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
