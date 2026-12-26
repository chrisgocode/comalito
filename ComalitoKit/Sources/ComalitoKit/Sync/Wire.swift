import Foundation

/// The JSON the server reads and writes. Times are whole milliseconds.
enum Wire {
    struct SaveRecipe: Encodable {
        struct Version: Encodable {
            var id: UUID
            var parentId: UUID?
            var schema: Int
            var content: RecipeContent
            var reason: String?
            var createdAt: Int
        }

        struct Source: Encodable {
            var recipeId: UUID
            var versionId: UUID
        }

        let type = "recipe.save"
        var id: UUID
        var recipeId: UUID
        var version: Version
        var forkedFrom: Source?
    }

    struct RecipeCommand: Encodable {
        enum Kind: String, Encodable {
            case delete = "recipe.delete"
            case restore = "recipe.restore"
        }

        var type: Kind
        var id: UUID
        var recipeId: UUID
    }

    struct SaveMeal: Encodable {
        let type = "meal.save"
        var id: UUID
        var mealId: UUID
        var schema: Int
        var photoId: UUID?
        var content: MealContent
        var updatedAt: Int
    }

    struct DeleteMeal: Encodable {
        let type = "meal.delete"
        var id: UUID
        var mealId: UUID
    }

    struct MealContent: Codable {
        var recipeId: UUID?
        var versionId: UUID?
        var title: String
        var cookedAt: Int
        var stars: Int?
        var note: String
        var crop: PhotoCrop?
        var rim: Rim
    }

    struct PushReply: Decodable {
        struct Result: Decodable {
            enum Status: String, Decodable { case applied, conflict, rejected }

            var id: UUID
            var status: Status
            var code: String?
        }

        var epoch: String
        var results: [Result]
    }

    struct PullReply: Decodable {
        var epoch: String
        var cursor: Int
        var more: Bool
        var items: [Item]
    }

    enum Item: Decodable {
        case recipe(Recipe)
        case version(Version)
        case meal(Meal)
        case photo(Photo)
        case publication(Publication)
        /// From a newer server. Ignored; the next app version pulls everything again.
        case unknown

        private enum Key: CodingKey { case kind }

        init(from decoder: any Decoder) throws {
            switch try decoder.container(keyedBy: Key.self).decode(String.self, forKey: .kind) {
            case "recipe": self = .recipe(try Recipe(from: decoder))
            case "version": self = .version(try Version(from: decoder))
            case "meal": self = .meal(try Meal(from: decoder))
            case "photo": self = .photo(try Photo(from: decoder))
            case "publication": self = .publication(try Publication(from: decoder))
            default: self = .unknown
            }
        }
    }

    struct Recipe: Decodable {
        var id: UUID
        var versionId: UUID
        var forkedRecipeId: UUID?
        var forkedVersionId: UUID?
        var forkedName: String?
        var createdAt: Int
        var updatedAt: Int
        var deletedAt: Int?
    }

    struct Version: Decodable {
        var id: UUID
        var recipeId: UUID
        var parentId: UUID?
        var schema: Int
        var content: RecipeContent
        var reason: String?
        var createdAt: Int
    }

    struct Meal: Decodable {
        var id: UUID
        var photoId: UUID?
        var schema: Int
        /// Nothing once a deleted meal has been erased.
        var content: MealContent?
        var updatedAt: Int
        var deletedAt: Int?

        private enum CodingKeys: CodingKey { case id, photoId, schema, content, updatedAt, deletedAt }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(UUID.self, forKey: .id)
            photoId = try values.decodeIfPresent(UUID.self, forKey: .photoId)
            schema = try values.decode(Int.self, forKey: .schema)
            content = try? values.decode(MealContent.self, forKey: .content)
            updatedAt = try values.decode(Int.self, forKey: .updatedAt)
            deletedAt = try values.decodeIfPresent(Int.self, forKey: .deletedAt)
        }
    }

    struct Photo: Decodable {
        var id: UUID
        var ready: Int
    }

    struct Publication: Decodable {
        var id: UUID
        var state: String
        var refusal: String?
        var liveVersionId: UUID?
        var livePhotoId: UUID?
        var hidden: Int
    }
}

extension Date {
    var milliseconds: Int { Int((timeIntervalSince1970 * 1000).rounded()) }
    init(milliseconds: Int) { self.init(timeIntervalSince1970: Double(milliseconds) / 1000) }
}
