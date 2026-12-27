import Foundation

/// Something on the home page: a meal somebody cooked, or a recipe somebody made public.
public struct Post: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case meal, recipe }

    public struct Author: Codable, Hashable, Identifiable, Sendable {
        public var id: UUID
        /// What the reader calls them: their name at home, or their public one. Nothing for somebody at home who left.
        public var name: String?
        /// Only for people who chose one, which makes them findable.
        public var handle: String?
        public var following: Bool

        /// For what needs a public profile.
        public var person: Person? {
            guard let name, let handle else { return nil }
            return Person(id: id, name: name, handle: handle, following: following)
        }
    }

    public var id: UUID
    public var kind: Kind
    public var author: Author
    /// Milliseconds since 1970, like every time from the server.
    public var sharedAt: Int
    public var title: String
    public var caption: String?
    public var photoId: UUID?
    public var crop: PhotoCrop?
    public var rim: Rim
    public var cookedAt: Int?
    public var servings: Int?
    /// How many the recipe has.
    public var ingredients: Int?
    /// Cooked from the reader's own recipe or a copy of it, or a recipe that began as theirs.
    public var isMyRecipe: Bool
    /// Only on the reader's own meals: who sees it now.
    public var state: String?
    public var refusal: String?
    public var liked: Bool
    public var replies: Int

    public var shared: Date { Date(milliseconds: sharedAt) }
    public var cooked: Date? { cookedAt.map { Date(milliseconds: $0) } }
}

public struct PostPage: Codable, Hashable, Sendable {
    public var posts: [Post]
    public var next: String?

    public init(from decoder: any Decoder) throws {
        /// A kind of post that only a newer app knows doesn't keep the others from showing.
        struct Known: Decodable {
            var post: Post?
            init(from decoder: any Decoder) throws { post = try? Post(from: decoder) }
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        posts = try values.decode([Known].self, forKey: .posts).compactMap(\.post)
        next = try values.decodeIfPresent(String.self, forKey: .next)
    }
}

public struct Reply: Decodable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// The reply this one answers. Never one that is an answer itself.
    public var answersId: UUID?
    public var text: String
    public var photoId: UUID?
    public var crop: PhotoCrop?
    public var createdAt: Int
    public var authorId: UUID
    public var authorName: String?
    /// The reader wrote it, or it is on their post.
    public var canRemove: Bool

    public var date: Date { Date(milliseconds: createdAt) }
}

/// Everything about one post.
public struct PostDetail: Decodable, Hashable, Sendable {
    public var post: Post
    /// The recipe it was cooked from, which the reader has when it is theirs or in the cookbook at home.
    public var recipeId: UUID?
    /// That recipe, or the one it was copied from, if it is public.
    public var recipe: PublicRecipe?
    /// Two names at most, without the reader's.
    public var likers: [String]
    /// How many like it, without the reader.
    public var otherLikes: Int
    public var replies: [Reply]
}

/// What somebody is about to say.
public struct NewReply: Encodable, Hashable, Sendable {
    /// Made on the phone, so sending it again after a lost answer doesn't say it twice.
    public var id: UUID
    public var text: String
    public var answers: UUID?
    public var photoId: UUID?
    public var crop: PhotoCrop?

    public init(id: UUID, text: String, answers: UUID? = nil, photoId: UUID? = nil, crop: PhotoCrop? = nil) {
        self.id = id
        self.text = text
        self.answers = answers
        self.photoId = photoId
        self.crop = crop
    }
}

extension API {
    public func posts(before cursor: String? = nil) async throws -> PostPage {
        try await get("/v1/posts", cursor.map { ["before": $0] } ?? [:])
    }

    public func post(_ id: UUID) async throws -> PostDetail { try await get("/v1/posts/\(id)") }

    public func postPhoto(_ id: UUID, _ size: Library.PhotoSize) async throws -> Data {
        try await data("/v1/posts/\(id)/photo/\(size.rawValue)")
    }

    public func replyPhoto(_ id: UUID, on post: UUID, _ size: Library.PhotoSize) async throws -> Data {
        try await data("/v1/posts/\(post)/replies/\(id)/photo/\(size.rawValue)")
    }

    public func setLiked(_ id: UUID, _ likes: Bool) async throws {
        try await call(likes ? "PUT" : "DELETE", "/v1/posts/\(id)/like")
    }

    /// Takes a few seconds when strangers can read it, because it is checked first.
    public func send(_ reply: NewReply, to post: UUID, photo: PhotoFiles.Prepared? = nil) async throws {
        if let photo, let id = reply.photoId {
            try await upload(photo.small, to: "/v1/photos/\(id)/small")
            try await upload(photo.large, to: "/v1/photos/\(id)/large")
        }
        try await call("POST", "/v1/posts/\(post)/replies", body: JSON.encode(reply), timeout: 60)
    }

    public func removeReply(_ id: UUID, from post: UUID) async throws {
        try await call("DELETE", "/v1/posts/\(post)/replies/\(id)")
    }

    public func followers() async throws -> [Post.Author] { try await people("/v1/people/followers") }

    public func blocked() async throws -> [Post.Author] { try await people("/v1/people/blocked") }

    /// People who may have no public name yet.
    private func people(_ path: String) async throws -> [Post.Author] {
        struct Known: Decodable {
            var id: UUID
            var name: String?
            var handle: String?
            var following: Bool?
        }
        struct Reply: Decodable { var people: [Known] }
        let reply: Reply = try await get(path)
        return reply.people.map {
            Post.Author(id: $0.id, name: $0.name, handle: $0.handle, following: $0.following ?? false)
        }
    }
}
