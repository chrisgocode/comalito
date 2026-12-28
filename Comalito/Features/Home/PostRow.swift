import ComalitoKit
import SwiftUI

/// One post on the home page. Always the same: who, their plate, its name, one line, and two buttons.
struct PostRow: View {
    var post: Post
    var diameter: CGFloat

    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: Destination.post(post.id)) {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(post.byline).type(.button)
                        Text(post.happened).type(.supporting).foregroundStyle(Color.secondaryInk)
                    }
                    PostPicture(post: post, diameter: diameter)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 16).padding(.bottom, 18)
                    Text(dish: post.title).type(.postName)
                    if let line = post.line {
                        Text(line).type(.reading).foregroundStyle(Color.secondaryInk).padding(.top, 4)
                    }
                    if let status = post.status {
                        Label(status.short, systemImage: status.icon).type(.supporting).padding(.top, 8)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            HStack {
                Button {
                    model.like(post, !post.liked)
                } label: {
                    HStack(spacing: 8) {
                        LikeIcon(isLiked: post.liked)
                        Text(post.liked ? "Liked" : "Like")
                    }
                    .frame(minHeight: 48).contentShape(.rect)
                }
                .accessibilityAddTraits(post.liked ? .isSelected : [])
                Spacer()
                NavigationLink(value: Destination.replies(post.id)) {
                    HStack(spacing: 8) {
                        Image(systemName: "bubble.left")
                        if post.replies > 0 { Text("\(post.replies)") }
                    }
                    .frame(minWidth: 48, minHeight: 48, alignment: .trailing).contentShape(.rect)
                }
                .accessibilityLabel(post.replies == 0 ? "Reply" : "\(post.replies.replies)")
            }
            .type(.button)
            .buttonStyle(.plain)
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, Space.margin)
        .padding(.top, 18)
        .padding(.bottom, 12)
        .accessibilityElement(children: .contain)
    }
}

/// Filled once it is given, so the difference is more than the word.
struct LikeIcon: View {
    var isLiked: Bool

    var body: some View {
        Image(systemName: isLiked ? "heart.fill" : "heart")
            .contentTransition(.symbolEffect(.replace))
            .animation(.easeOut(duration: 0.2), value: isLiked)
            .sensoryFeedback(.selection, trigger: isLiked)
    }
}

/// A meal is its plate. A recipe is its comal, with the photo its cook chose.
struct PostPicture: View {
    var post: Post
    var diameter: CGFloat

    @Environment(AppModel.self) private var model

    var body: some View {
        // Nothing to see on it, so it needs less room.
        let size = post.photoId == nil && diameter > 200 ? 200 : diameter
        Group {
            switch post.kind {
            case .meal: Plate(photoID: post.photoId, crop: post.crop, rim: post.rim, diameter: size)
            case .recipe:
                ZStack {
                    Comal(title: post.title, diameter: size)
                    if post.photoId != nil {
                        Plate(photoID: post.photoId, crop: post.crop, rim: post.rim, diameter: size * 0.82)
                    }
                }
            }
        }
        .environment(\.photos, model.feed?.photos(of: post) ?? PhotoLoader())
        .accessibilityHidden(true)
    }
}

/// The gap between posts. Nothing else on the page looks like it.
struct Band: View {
    var body: some View { Rectangle().fill(Color.band).frame(height: 10).accessibilityHidden(true) }
}

// MARK: - Words

extension Post {
    var isMine: Bool { state != nil }

    /// "Rosa Medina"
    var byline: String { author.name ?? String(localized: "Someone") }

    /// "cooked this 12 min ago"
    var happened: String {
        switch kind {
        case .recipe where isMyRecipe: String(localized: "shared a recipe based on yours \(shared.ago)")
        case .recipe: String(localized: "shared a recipe \(shared.ago)")
        case .meal where isMyRecipe: String(localized: "cooked your recipe \(when)")
        case .meal: String(localized: "cooked this \(when)")
        }
    }

    /// Only the day is chosen for a meal, so the time is that of sharing it, if that was the same day.
    private var when: String {
        guard let cooked, Day(cooked) != Day(shared) else { return shared.ago }
        return cooked.ago
    }

    /// What its cook says about it, or how big a recipe is.
    var line: String? {
        guard kind == .recipe else { return caption }
        let parts = [
            ingredients.flatMap { count in
                switch count {
                case 0: nil
                case 1: String(localized: "1 ingredient")
                default: String(localized: "\(count) ingredients")
                }
            },
            servings.map { String(localized: "serves \($0)") },
        ]
        let line = parts.compactMap(\.self).joined(separator: ", ")
        return line.isEmpty ? nil : line.capitalizedFirst
    }

    struct Status {
        var icon: String
        var title: LocalizedStringKey
        /// Under a post in the list.
        var short: LocalizedStringKey
        var text: LocalizedStringKey
    }

    /// Only for whose meal it is, when not everyone they chose sees it.
    var status: Status? { MealRecord.Sharing(state: state, refusal: refusal)?.status }
}

extension MealRecord.Sharing {
    fileprivate init?(state: String?, refusal: String?) {
        switch state {
        case "checking": self = .checking
        case "refused": self = .refused(refusal ?? "")
        case "hidden": self = .hidden
        default: return nil
        }
    }

    var status: Post.Status? {
        switch self {
        case .onlyMe, .home, .followers: nil
        case .checking:
            Post.Status(
                icon: "clock",
                title: "Being checked",
                short: "Being checked before followers see it",
                text: "People who follow you see it once that’s done."
            )
        case .refused(let code):
            Post.Status(
                icon: "exclamationmark.circle",
                title: "Not shown to followers",
                short: "Not shown to followers",
                text: Self.reason(code)
            )
        case .hidden:
            Post.Status(
                icon: "eye.slash",
                title: "Hidden for now",
                short: "Hidden for now",
                text: "Several people reported it. Only you can see it until someone has looked."
            )
        }
    }

    private static func reason(_ code: String) -> LocalizedStringKey {
        switch code {
        case "contact_details": "It has a phone number, address or email in it. Take it out to show it."
        case "unsafe_photo": "People you don’t know can’t be shown this photo. Choose another one, or none."
        default: "People you don’t know can’t be shown some of the words. Change them to show it."
        }
    }
}

extension Int {
    /// "3 replies"
    var replies: String { self == 1 ? String(localized: "1 reply") : String(localized: "\(self) replies") }
}

extension String {
    var capitalizedFirst: String { prefix(1).localizedUppercase + dropFirst() }
}

extension Date {
    /// "just now", "12 min ago", "1 hour ago", "yesterday", "on Friday" or "on 3 May".
    var ago: String {
        let minutes = Int(Date.now.timeIntervalSince(self) / 60)
        if minutes < 1 { return String(localized: "just now") }
        if minutes < 60 { return String(localized: "\(minutes) min ago") }
        // Last night is still hours ago in the morning.
        guard minutes < 12 * 60 || Day(self) == Day() else { return asWhen }
        let hours = minutes / 60
        return hours == 1 ? String(localized: "1 hour ago") : String(localized: "\(hours) hours ago")
    }
}

extension AppModel {
    /// Shows at once and says so if it couldn't be sent.
    func like(_ post: Post, _ likes: Bool) {
        Task {
            guard let feed, await !feed.setLiked(post.id, likes) else { return }
            problem = "That didn’t work. Check your connection and try again."
        }
    }
}
