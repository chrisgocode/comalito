import Foundation

public struct Person: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var handle: String
    public var following: Bool?

    public init(id: UUID, name: String, handle: String, following: Bool? = nil) {
        self.id = id
        self.name = name
        self.handle = handle
        self.following = following
    }
}

/// A recipe someone made public.
public struct PublicRecipe: Codable, Hashable, Identifiable, Sendable {
    public struct Source: Codable, Hashable, Sendable {
        public var recipeId: UUID
        public var versionId: UUID?
        public var userId: UUID?
        public var name: String
        /// What the original said, when this reader may see it.
        public var content: RecipeContent?
    }

    public var recipeId: UUID
    public var versionId: UUID
    public var schema: Int
    public var content: RecipeContent
    public var changes: [PublicChange]
    public var photoId: UUID?
    public var crop: PhotoCrop?
    public var publishedAt: Int
    public var author: Person
    public var forkedFrom: Source?

    public var id: UUID { recipeId }
    public var date: Date { Date(milliseconds: publishedAt) }

    /// What the author changed compared with the original, if this began as someone else's recipe.
    public var changesFromOriginal: [RecipeChange] {
        forkedFrom?.content.map { RecipeChange.between($0, content) } ?? []
    }

    /// Where to share it with people who don't have the app.
    public func link(from server: URL) -> URL { Self.link(recipeId, from: server) }

    public static func link(_ recipeID: UUID, from server: URL) -> URL {
        server.appending(path: "r/\(recipeID.uuidString.lowercased())")
    }
}

/// One line of "What changed, and why", published with the recipe.
public struct PublicChange: Codable, Hashable, Sendable {
    public var name: String
    public var old: String?
    public var new: String?
    public var reason: String?
    /// Milliseconds since 1970.
    public var at: Int

    public init(_ change: DatedChange) {
        name = change.change.name
        old = change.change.old
        new = change.change.new
        reason = change.reason
        at = change.date.milliseconds
    }

    public var date: Date { Date(milliseconds: at) }
}

public struct Feed: Codable, Hashable, Sendable {
    public var recipes: [PublicRecipe]
    public var next: Int?

    public init(recipes: [PublicRecipe] = [], next: Int? = nil) {
        self.recipes = recipes
        self.next = next
    }
}

public struct Profile: Codable, Hashable, Sendable {
    public var person: Person
    public var recipes: [PublicRecipe]
    public var next: Int?
}

public enum ReportReason: String, CaseIterable, Encodable, Sendable {
    case notARecipe = "not_a_recipe"
    case copied
    case privateDetails = "private_details"
    case hatefulOrSexual = "hateful_or_sexual"
    case dangerous
    case other
}

extension API {
    private struct People: Decodable { var people: [Person] }

    private nonisolated func before(_ cursor: Int?) -> [String: String] { cursor.map { ["before": String($0)] } ?? [:] }

    public func feed(before cursor: Int? = nil) async throws -> Feed { try await get("/v1/feed", before(cursor)) }

    public func searchFriendsRecipes(_ text: String) async throws -> [PublicRecipe] {
        let reply: Feed = try await get("/v1/feed/search", ["q": text])
        return reply.recipes
    }

    public func recipe(_ id: UUID) async throws -> PublicRecipe {
        try JSONDecoder().decode(PublicRecipe.self, from: await publicData("/v1/public/\(id)"))
    }

    public func recipePhoto(_ recipeID: UUID, _ size: Library.PhotoSize) async throws -> Data {
        try await publicData("/v1/public/\(recipeID)/photo/\(size.rawValue)")
    }

    public func searchPeople(_ text: String) async throws -> [Person] {
        let reply: People = try await get("/v1/people", ["q": text])
        return reply.people
    }

    public func following() async throws -> [Person] {
        let reply: People = try await get("/v1/people/following")
        return reply.people
    }

    public func blocked() async throws -> [Person] {
        let reply: People = try await get("/v1/people/blocked")
        return reply.people
    }

    public func profile(_ id: UUID, before cursor: Int? = nil) async throws -> Profile {
        try await get("/v1/people/\(id)", before(cursor))
    }

    public func setFollowing(_ id: UUID, _ follows: Bool) async throws {
        try await call(follows ? "PUT" : "DELETE", "/v1/people/\(id)/follow")
    }

    public func setBlocked(_ id: UUID, _ isBlocked: Bool) async throws {
        try await call(isBlocked ? "PUT" : "DELETE", "/v1/people/\(id)/block")
    }

    public func report(person: UUID, recipe: UUID? = nil, reason: ReportReason) async throws {
        struct Body: Encodable {
            var userId: UUID
            var recipeId: UUID?
            var reason: ReportReason
        }
        try await call("POST", "/v1/reports", body: JSON.encode(Body(userId: person, recipeId: recipe, reason: reason)))
    }

    func publish(_ recipeID: UUID, version: UUID, photo: UUID?, crop: PhotoCrop?, changes: [PublicChange]) async throws
    {
        struct Body: Encodable {
            var versionId: UUID
            var photoId: UUID?
            var crop: PhotoCrop?
            var changes: [PublicChange]
        }
        let body = Body(versionId: version, photoId: photo, crop: crop, changes: Array(changes.prefix(100)))
        try await call("POST", "/v1/recipes/\(recipeID)/publish", body: JSON.encode(body))
    }

    func unpublish(_ recipeID: UUID) async throws { try await call("DELETE", "/v1/recipes/\(recipeID)/publish") }

    struct ProfileReply: Decodable {
        var name: String?
        var handle: String?
    }

    func saveProfile(name: String, handle: String) async throws -> ProfileReply {
        try await call("PATCH", "/v1/me", body: JSON.encode(["name": name, "handle": handle]))
    }

    func deleteAccount() async throws { try await call("DELETE", "/v1/me") }

    /// Sends only the words, never the recording, after the person has agreed.
    func write(_ transcript: Transcript) async throws -> RecipeDraft {
        let written = try await draft(
            RecipeWriter.wordsToSend(transcript),
            language: transcript.language,
            isWritten: transcript.isWritten == true
        )
        var draft = RecipeWriter.check(written, against: transcript)
        draft.isFromServer = true
        return draft
    }

    /// Works a recipe out from a video's pictures. Only after the person has agreed to send those too.
    func look(at stills: [Data], with transcript: Transcript) async throws -> RecipeDraft {
        struct Body: Encodable {
            var pictures: [Data]
            var words: String
            var language: String
        }
        let words = String(transcript.text.prefix(4000))
        // The server takes 2 MB. Base64 adds a third.
        var pictures = stills
        while pictures.count > 8, pictures.reduce(0, { $0 + $1.count }) > 1_400_000 {
            pictures = pictures.enumerated().filter { $0.offset % 4 != 3 }.map(\.element)
        }
        let body = JSON.encode(Body(pictures: pictures, words: words, language: transcript.language))
        let reply: DraftReply = try await call("POST", "/v1/draft/look", body: body, timeout: 180)
        return RecipeDraft(seen: reply.written)
    }

    private struct DraftReply: Decodable {
        struct Ingredient: Decodable {
            var amount: String?
            var name: String
        }

        struct Step: Decodable {
            var text: String
            var minutes: Int?
        }

        var title: String
        var from: String?
        var servings: Int?
        var ingredients: [Ingredient]
        var steps: [Step]

        var written: WrittenRecipe {
            WrittenRecipe(
                title: title,
                from: from ?? "",
                servings: servings ?? 0,
                ingredients: ingredients.map { .init(quantity: $0.amount ?? "", name: $0.name) },
                steps: steps.map { .init(text: $0.text, minutes: $0.minutes ?? 0) }
            )
        }
    }

    private func draft(_ words: String, language: String, isWritten: Bool) async throws -> WrittenRecipe {
        struct Body: Encodable {
            var transcript: String
            var language: String
            var written: Bool
        }
        let body = JSON.encode(Body(transcript: words, language: language, written: isWritten))
        let reply: DraftReply = try await call("POST", "/v1/draft", body: body, timeout: 180)
        return reply.written
    }
}
