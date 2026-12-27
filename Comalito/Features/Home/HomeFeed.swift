import ComalitoKit
import Foundation
import Observation

/// What is on the home page. One for each account, so a like is the same in the list and on the opened post.
@Observable final class HomeFeed {
    /// Every post seen so far, also ones opened from somewhere else.
    private var known: [UUID: Post] = [:]
    private var order: [UUID] = []
    private var next: String?
    /// Something was shown, perhaps from last time.
    private(set) var isLoaded = false
    private(set) var isOffline = false
    /// Something was sent since it was loaded, so there may be more.
    var isStale = false

    private let session: Session
    private let folder: URL
    @ObservationIgnored private var isLoadingMore = false
    @ObservationIgnored private var liking: Set<UUID> = []
    @ObservationIgnored private var lastLoaded = Date.distantPast

    init(session: Session, account: UUID) {
        self.session = session
        folder = URL.cachesDirectory.appending(path: "home-\(account.uuidString.lowercased())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    var posts: [Post] { order.compactMap { known[$0] } }
    /// Everything was read.
    var isAtEnd: Bool { isLoaded && next == nil && !isOffline }

    func post(_ id: UUID) -> Post? { known[id] }

    // MARK: - Loading

    private var saved: URL { folder.appending(path: "page.json") }

    /// What it showed last time, until the latest arrives or when there is no connection.
    func showSaved() {
        guard !isLoaded, let data = try? Data(contentsOf: saved),
            let page = try? JSONDecoder().decode(PostPage.self, from: data)
        else { return }
        show(page)
    }

    func refresh() async {
        do {
            let page = try await session.api.posts()
            show(page)
            isOffline = false
            isStale = false
            lastLoaded = .now
            try? JSONEncoder().encode(page).write(to: saved, options: .atomic)
            forgetPhotos()
        } catch {
            guard !Task.isCancelled else { return }
            isOffline = true
            // The next sync that gets through asks again.
            isStale = false
        }
    }

    /// When the page comes on screen: only if it was a while ago, or something was sent since.
    func refreshIfOld() async {
        if isStale || isOffline || lastLoaded < .now.addingTimeInterval(-60) { await refresh() }
    }

    func loadMore() async {
        guard let cursor = next, !isLoadingMore, !isOffline else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        // It was refreshed meanwhile, or there is no connection. Scrolling asks again.
        guard let page = try? await session.api.posts(before: cursor), next == cursor else { return }
        for post in page.posts { known[post.id] = post }
        order += page.posts.map(\.id).filter { !order.contains($0) }
        next = page.next
    }

    private func show(_ page: PostPage) {
        for post in page.posts { known[post.id] = post }
        order = page.posts.map(\.id)
        next = page.next
        isLoaded = true
    }

    /// The latest about one post, which may not be on the page.
    func learn(_ post: Post) { known[post.id] = post }

    func forget(_ id: UUID) {
        order.removeAll { $0 == id }
        known[id] = nil
    }

    // MARK: - Likes

    /// Shows at once. Returns whether the server has it too; if not, it is as it was before.
    func setLiked(_ id: UUID, _ likes: Bool) async -> Bool {
        known[id]?.liked = likes
        // Several quick taps are sent one after another, and only the last one counts.
        guard liking.insert(id).inserted else { return true }
        defer { liking.remove(id) }
        while let wanted = known[id]?.liked {
            do {
                try await session.api.setLiked(id, wanted)
            } catch {
                known[id]?.liked = !wanted
                return false
            }
            if known[id]?.liked == wanted { break }
        }
        return true
    }

    // MARK: - Photos

    /// The person's own from this phone, everyone else's from the server and then from Caches.
    func photos(of post: Post) -> PhotoLoader {
        if post.kind == .meal, post.author.id == session.account?.userID {
            return PhotoLoader(longestSide: 1500) { [session] in await session.photo($0, $1) }
        }
        return PhotoLoader(longestSide: 1500) { [session, folder] photo, size in
            let file = folder.appending(path: "\(photo.uuidString.lowercased())-\(size.rawValue)")
            if let data = try? Data(contentsOf: file) { return data }
            guard let data = try? await session.api.postPhoto(post.id, size) else { return nil }
            try? data.write(to: file, options: .atomic)
            return data
        }
    }

    func photos(ofRepliesTo post: UUID, _ replies: [Reply]) -> PhotoLoader {
        PhotoLoader(longestSide: 1500) { [session] photo, size in
            guard let reply = replies.first(where: { $0.photoId == photo }) else { return nil }
            return try? await session.api.replyPhoto(reply.id, on: post, size)
        }
    }

    /// What somebody took back, or what is long past, isn't kept here either.
    private func forgetPhotos() {
        let kept = Set(posts.compactMap { $0.photoId?.uuidString.lowercased() })
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            let name = file.lastPathComponent
            guard name != saved.lastPathComponent, !kept.contains(String(name.prefix(36))) else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }
}
